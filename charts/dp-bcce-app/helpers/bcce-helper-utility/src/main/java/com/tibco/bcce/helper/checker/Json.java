package com.tibco.bcce.helper.checker;

import java.util.ArrayList;
import java.util.List;

/**
 * A deliberately tiny, read-only JSON accessor: enough to pull a handful of named scalars and
 * string arrays out of a Kubernetes API response, and nothing else.
 *
 * <p>WHY THIS EXISTS INSTEAD OF A JSON LIBRARY. The helper utility ships as a fat JAR built with
 * {@code DuplicatesStrategy.EXCLUDE}, and its runtime classpath today contains NO JSON library at
 * all (verified against the resolved {@code runtimeClasspath}: no Jackson, no Gson). Adding one
 * to satisfy five field reads would put a new transitive tree into that jar -- and BCCE-5205 is
 * the standing reminder of what EXCLUDE does to a fat JAR when two dependencies collide: it
 * silently dropped every JDBC driver's {@code java.sql.Driver} service file but MySQL's. Five
 * fields do not justify that risk.
 *
 * <p>WHY IT IS NOT A REGEX. The one field this checker actually reasons about --
 * {@code accessModes} -- appears TWICE in a PersistentVolumeClaim, once under {@code spec} (what
 * was asked for) and once under {@code status} (what was granted). Comparing the granted set
 * against expectations is the entire point of the check, so a scanner that cannot tell the two
 * apart would confidently compare the request against itself and always agree. Everything here
 * is therefore PATH-addressed and depth-aware: {@code get(body, "status", "accessModes")} will
 * not match the {@code spec} copy.
 *
 * <p>WHAT IT DOES NOT DO. No numbers, no booleans, no nested arrays, no unicode escape decoding
 * beyond the six two-character escapes, no pretty-printing, no writing. It is not a general
 * parser and must not grow into one; if a future check needs real JSON, that is the moment to
 * revisit the dependency question rather than extend this class.
 *
 * <p>Malformed or unexpected input yields {@code null} / an empty list rather than an exception.
 * A checker that cannot read a field must report "not verified" and carry on -- never crash a
 * pod's init container over a response shape.
 */
final class Json {

    private Json() {
    }

    /**
     * The string value at {@code path}, or null if any segment is absent or the value is not a
     * string. {@code path} is walked as nested objects: {@code ("spec","local","path")}.
     */
    static String string(String json, String... path) {
        int v = valueStart(json, path);
        if (v < 0 || v >= json.length() || json.charAt(v) != '"') {
            return null;
        }
        return readString(json, v);
    }

    /**
     * The array-of-strings at {@code path}, or an empty list if absent or not an array.
     * Non-string elements are skipped rather than failing the whole read.
     */
    static List<String> stringArray(String json, String... path) {
        List<String> out = new ArrayList<>();
        int v = valueStart(json, path);
        if (v < 0 || v >= json.length() || json.charAt(v) != '[') {
            return out;
        }
        int i = v + 1;
        while (i < json.length()) {
            char c = json.charAt(i);
            if (c == ']') {
                return out;
            }
            if (c == '"') {
                String s = readString(json, i);
                if (s != null) {
                    out.add(s);
                }
                i = skipValue(json, i);
                continue;
            }
            if (c == '{' || c == '[') {
                // Not a string element; step over it whole rather than descending into it.
                i = skipValue(json, i);
                continue;
            }
            i++;
        }
        return out;
    }

    // ----------------------------------------------------------------------------------------
    // Scanning
    // ----------------------------------------------------------------------------------------

    /** Index of the first character of the value at {@code path}, or -1. */
    private static int valueStart(String json, String... path) {
        if (json == null || path.length == 0) {
            return -1;
        }
        int objStart = indexOfChar(json, '{', 0);
        if (objStart < 0) {
            return -1;
        }
        int cur = objStart;
        for (int seg = 0; seg < path.length; seg++) {
            int v = memberValue(json, cur, path[seg]);
            if (v < 0) {
                return -1;
            }
            if (seg == path.length - 1) {
                return v;
            }
            if (v >= json.length() || json.charAt(v) != '{') {
                return -1;
            }
            cur = v;
        }
        return -1;
    }

    /**
     * Index of the value for {@code key} among the IMMEDIATE members of the object starting at
     * {@code objStart}, or -1. Depth tracking is what keeps a nested {@code "accessModes"} from
     * matching when the caller asked for the one at this level.
     */
    private static int memberValue(String json, int objStart, String key) {
        int i = objStart + 1;
        int depth = 0;
        while (i < json.length()) {
            char c = json.charAt(i);
            if (c == '"') {
                int keyEnd = endOfString(json, i);
                if (keyEnd < 0) {
                    return -1;
                }
                if (depth == 0) {
                    String name = readString(json, i);
                    int colon = skipWhitespace(json, keyEnd + 1);
                    if (colon < json.length() && json.charAt(colon) == ':') {
                        int v = skipWhitespace(json, colon + 1);
                        if (key.equals(name)) {
                            return v;
                        }
                        i = skipValue(json, v);
                        continue;
                    }
                }
                i = keyEnd + 1;
                continue;
            }
            if (c == '{' || c == '[') {
                depth++;
            } else if (c == '}' || c == ']') {
                if (depth == 0) {
                    return -1; // end of this object without a match
                }
                depth--;
            }
            i++;
        }
        return -1;
    }

    /** Index just past the value beginning at {@code i}. */
    private static int skipValue(String json, int i) {
        if (i >= json.length()) {
            return json.length();
        }
        char c = json.charAt(i);
        if (c == '"') {
            int e = endOfString(json, i);
            return e < 0 ? json.length() : e + 1;
        }
        if (c == '{' || c == '[') {
            int depth = 0;
            int k = i;
            while (k < json.length()) {
                char d = json.charAt(k);
                if (d == '"') {
                    int e = endOfString(json, k);
                    k = e < 0 ? json.length() : e + 1;
                    continue;
                }
                if (d == '{' || d == '[') {
                    depth++;
                } else if (d == '}' || d == ']') {
                    depth--;
                    if (depth == 0) {
                        return k + 1;
                    }
                }
                k++;
            }
            return json.length();
        }
        int k = i;
        while (k < json.length() && ",}]".indexOf(json.charAt(k)) < 0) {
            k++;
        }
        return k;
    }

    /** Index of the closing quote of the string starting at {@code start}, or -1. */
    private static int endOfString(String json, int start) {
        int i = start + 1;
        while (i < json.length()) {
            char c = json.charAt(i);
            if (c == '\\') {
                i += 2;
                continue;
            }
            if (c == '"') {
                return i;
            }
            i++;
        }
        return -1;
    }

    /** Decodes the string literal starting at {@code start}, or null if unterminated. */
    private static String readString(String json, int start) {
        int end = endOfString(json, start);
        if (end < 0) {
            return null;
        }
        StringBuilder sb = new StringBuilder(end - start);
        int i = start + 1;
        while (i < end) {
            char c = json.charAt(i);
            if (c != '\\') {
                sb.append(c);
                i++;
                continue;
            }
            if (i + 1 >= end) {
                break;
            }
            char e = json.charAt(i + 1);
            switch (e) {
                case 'n': sb.append('\n'); break;
                case 't': sb.append('\t'); break;
                case 'r': sb.append('\r'); break;
                case 'b': sb.append('\b'); break;
                case 'f': sb.append('\f'); break;
                case 'u':
                    if (i + 5 < end + 1 && i + 6 <= json.length()) {
                        try {
                            sb.append((char) Integer.parseInt(json.substring(i + 2, i + 6), 16));
                        } catch (NumberFormatException ignored) {
                            sb.append('?');
                        }
                        i += 6;
                        continue;
                    }
                    sb.append('?');
                    break;
                default: sb.append(e); break;
            }
            i += 2;
        }
        return sb.toString();
    }

    private static int skipWhitespace(String json, int i) {
        int k = i;
        while (k < json.length() && Character.isWhitespace(json.charAt(k))) {
            k++;
        }
        return k;
    }

    private static int indexOfChar(String json, char c, int from) {
        for (int i = from; i < json.length(); i++) {
            if (json.charAt(i) == c) {
                return i;
            }
        }
        return -1;
    }
}
