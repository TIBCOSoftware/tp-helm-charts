package com.tibco.bcce.helper.checker;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.Arrays;
import java.util.Collections;

import org.junit.Test;

/**
 * Tests for {@link Json}, the five-field JSON reader {@link StorageChecker} uses instead of a
 * library (BCCE-6027 P2-T5).
 *
 * <p>THE FIRST TEST IS THE REASON THE CLASS EXISTS. A PersistentVolumeClaim carries
 * {@code accessModes} TWICE -- under {@code spec} (requested) and under {@code status}
 * (granted) -- and the whole point of the check is to compare the granted set against what the
 * chart asked for. A reader that cannot tell the two apart would compare the request with
 * itself and always agree, turning a real check into a rubber stamp. Everything else here
 * guards the scanner against the ways a hand-written one goes wrong: braces inside strings,
 * escaped quotes, keys that appear at a deeper level, and absent fields.
 */
public class JsonTest {

    /** A realistic PVC, trimmed: spec asks for RWX, status granted only RWO. */
    private static final String PVC_DOWNGRADED =
            "{\"kind\":\"PersistentVolumeClaim\","
          + "\"metadata\":{\"name\":\"inst-data-pvc\",\"namespace\":\"bcce\"},"
          + "\"spec\":{\"accessModes\":[\"ReadWriteMany\"],\"storageClassName\":\"standard\","
          + "\"volumeName\":\"pvc-abc123\",\"resources\":{\"requests\":{\"storage\":\"10Gi\"}}},"
          + "\"status\":{\"phase\":\"Bound\",\"accessModes\":[\"ReadWriteOnce\"],"
          + "\"capacity\":{\"storage\":\"10Gi\"}}}";

    @Test
    public void should_readGrantedNotRequested_when_accessModesAppearsInBothSpecAndStatus() {
        assertEquals("the granted set is the one under status",
                Collections.singletonList("ReadWriteOnce"),
                Json.stringArray(PVC_DOWNGRADED, "status", "accessModes"));
        assertEquals("and the requested set must still be addressable separately",
                Collections.singletonList("ReadWriteMany"),
                Json.stringArray(PVC_DOWNGRADED, "spec", "accessModes"));
    }

    @Test
    public void should_readNestedScalars_when_pathHasSeveralSegments() {
        assertEquals("Bound", Json.string(PVC_DOWNGRADED, "status", "phase"));
        assertEquals("pvc-abc123", Json.string(PVC_DOWNGRADED, "spec", "volumeName"));
        assertEquals("standard", Json.string(PVC_DOWNGRADED, "spec", "storageClassName"));
        assertEquals("inst-data-pvc", Json.string(PVC_DOWNGRADED, "metadata", "name"));
        assertEquals("10Gi", Json.string(PVC_DOWNGRADED, "spec", "resources", "requests", "storage"));
    }

    @Test
    public void should_returnNull_when_theFieldIsAbsent() {
        assertNull(Json.string(PVC_DOWNGRADED, "status", "nosuchfield"));
        assertNull(Json.string(PVC_DOWNGRADED, "nosuchobject", "phase"));
        assertTrue(Json.stringArray(PVC_DOWNGRADED, "status", "nosuchlist").isEmpty());
    }

    @Test
    public void should_notMatchADeeperKey_when_itIsAbsentAtTheRequestedLevel() {
        // "storage" exists only at spec.resources.requests.storage, never at the top level.
        assertNull(Json.string(PVC_DOWNGRADED, "storage"));
        assertNull(Json.string(PVC_DOWNGRADED, "spec", "storage"));
    }

    @Test
    public void should_readAThreeLevelPath_when_theValueIsNested() {
        String nested = "{\"spec\":{\"local\":{\"path\":\"/mnt/bcce/edi\"},"
                + "\"storageClassName\":\"no-prov\"}}";
        assertEquals("/mnt/bcce/edi", Json.string(nested, "spec", "local", "path"));
        assertEquals("no-prov", Json.string(nested, "spec", "storageClassName"));
        assertNull(Json.string(nested, "spec", "csi", "driver"));
    }

    @Test
    public void should_notBeFooled_when_stringsContainBracesOrEscapedQuotes() {
        String tricky = "{\"metadata\":{\"annotations\":{\"note\":\"a {\\\"nested\\\"} : brace\"}},"
                + "\"status\":{\"phase\":\"Bound\"}}";
        assertEquals("Bound", Json.string(tricky, "status", "phase"));
        assertEquals("a {\"nested\"} : brace",
                Json.string(tricky, "metadata", "annotations", "note"));
    }

    @Test
    public void should_surviveWhitespace_when_theBodyIsPrettyPrinted() {
        String pretty = "{\n  \"status\" : {\n    \"phase\" : \"Bound\",\n"
                + "    \"accessModes\" : [\n      \"ReadWriteMany\",\n      \"ReadOnlyMany\"\n    ]\n  }\n}";
        assertEquals("Bound", Json.string(pretty, "status", "phase"));
        assertEquals(Arrays.asList("ReadWriteMany", "ReadOnlyMany"),
                Json.stringArray(pretty, "status", "accessModes"));
    }

    @Test
    public void should_decodeTheCommonEscapes_when_readingAString() {
        assertEquals("a\nb\tc\"d\\e",
                Json.string("{\"k\":\"a\\nb\\tc\\\"d\\\\e\"}", "k"));
    }

    @Test
    public void should_returnEmptyOrNull_when_theBodyIsGarbage() {
        assertNull(Json.string("", "a"));
        assertNull(Json.string("not json at all", "a"));
        assertNull(Json.string("{\"a\":", "a"));
        assertNull(Json.string(null, "a"));
        assertTrue(Json.stringArray("{{{{", "a").isEmpty());
    }

    @Test
    public void should_skipNonStringElements_when_anArrayIsMixed() {
        assertEquals(Arrays.asList("x", "y"),
                Json.stringArray("{\"k\":[\"x\",{\"o\":\"no\"},3,[\"nested\"],\"y\"]}", "k"));
    }
}
