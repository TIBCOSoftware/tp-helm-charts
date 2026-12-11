package com.tibco.bcce.helper.checker;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.Collection;

import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManagerFactory;

/**
 * A minimal read-only client for the in-cluster Kubernetes API, used by {@link StorageChecker}
 * to look at the claim behind a mounted store.
 *
 * <p>WHY IT IS HAND-ROLLED AND WHY IT IS ALLOWED TO FAIL. Two constraints shape this class.
 *
 * <p>First, NO NEW DEPENDENCY. The helper's fat JAR is built with
 * {@code DuplicatesStrategy.EXCLUDE} and pulling in a Kubernetes client would drag a large
 * transitive tree through it -- the failure mode BCCE-5205 already paid for once. Everything
 * here is {@code javax.net.ssl} plus {@link HttpURLConnection} from the JDK, and the responses
 * are read with {@link Json}.
 *
 * <p>Second: <b>THIS CLIENT READS ONLY NAMESPACED OBJECTS, AND A REFUSAL IS STILL NOT A
 * FAILURE.</b> Design D1.1b makes it an invariant that the chart emits zero cluster-scoped
 * objects -- no ClusterRole, no ClusterRoleBinding -- and rejected an entire storage mode to
 * keep it. Two cluster-scoped readers ({@code getPv}, {@code getStorageClass}) lived here until
 * BCCE-6027 S4 and were removed: they served checks that 403'd on every conforming cluster, so
 * they advertised a verification that never happened. See {@link StorageChecker} for the
 * measurement and for why reinstating them is an RBAC decision before it is a code one.
 *
 * <p>What remains is {@link #getPvc}, which needs only the namespaced Role the chart ships --
 * but the degradation contract stays, because a namespaced read can still legitimately fail:
 * every BCCE pod sets {@code automountServiceAccountToken: false} and the chart
 * mounts an explicit projected token ({@code kube-api-access}) only on the storage-preflight
 * containers, so a pod from a hand-edited manifest may have none; a Role may not have been
 * applied on a cluster the chart did not install; or the apiserver may simply be unreachable
 * from an init container (for instance a namespace with a deny-all NetworkPolicy and no API
 * egress).
 *
 * <p>THE TOKEN IS RE-READ ON EVERY REQUEST. The projected token lives for an hour
 * and the kubelet rotates it on disk before it expires, so a value cached at startup would
 * eventually draw a 401. An init container normally finishes in seconds, but re-reading costs
 * one small file read per request, so this class never holds the token longer than that.
 *
 * <p>So {@link Result} still distinguishes THREE outcomes rather than two: verified,
 * refused/unavailable, or a genuine transport error. Collapsing the middle one into either of
 * the others is the whole bug this class is written to avoid -- treating a refusal as a failure
 * would block pods that are perfectly healthy, and treating it as a pass would report a check as
 * done that never ran.
 */
final class KubeApi {

    /** Where the kubelet projects the pod's service-account credentials. */
    static final String SA_DIR = "/var/run/secrets/kubernetes.io/serviceaccount";

    private static final int CONNECT_TIMEOUT_MS = 5000;
    private static final int READ_TIMEOUT_MS = 5000;

    private final String base;
    /** The token file, re-read on every request because the kubelet rotates the token on disk. */
    private final Path tokenFile;
    /** The token as read at startup: only the fallback when a re-read fails. */
    private final String startupToken;
    private final String namespace;
    private final SSLSocketFactory socketFactory;

    private KubeApi(String base, Path tokenFile, String startupToken, String namespace,
            SSLSocketFactory socketFactory) {
        this.base = base;
        this.tokenFile = tokenFile;
        this.startupToken = startupToken;
        this.namespace = namespace;
        this.socketFactory = socketFactory;
    }

    /** The pod's own namespace, or null when the service-account volume is absent. */
    String namespace() {
        return namespace;
    }

    /**
     * A client, or null when this pod has no usable service-account credentials: either none are
     * mounted at all -- a legitimate configuration ({@code automountServiceAccountToken: false}),
     * not an error -- or they are mounted but unreadable or empty, which IS a fault.
     * {@link #unavailableReason} tells the two apart. Callers treat null as "not verified".
     */
    static KubeApi available(Path saDir) {
        try {
            Path tokenFile = saDir.resolve("token");
            Path nsFile = saDir.resolve("namespace");
            Path caFile = saDir.resolve("ca.crt");
            if (!Files.isReadable(tokenFile) || !Files.isReadable(nsFile)) {
                return null;
            }
            String token = new String(Files.readAllBytes(tokenFile), StandardCharsets.UTF_8).trim();
            String ns = new String(Files.readAllBytes(nsFile), StandardCharsets.UTF_8).trim();
            if (token.isEmpty() || ns.isEmpty()) {
                return null;
            }
            String host = env("KUBERNETES_SERVICE_HOST", "kubernetes.default.svc");
            String port = env("KUBERNETES_SERVICE_PORT", "443");
            // An IPv6 literal from the downward API arrives bare and must be bracketed in a URL.
            if (host.indexOf(':') >= 0 && host.charAt(0) != '[') {
                host = "[" + host + "]";
            }
            SSLSocketFactory sf = Files.isReadable(caFile) ? trustFrom(caFile) : null;
            return new KubeApi("https://" + host + ":" + port, tokenFile, token, ns, sf);
        } catch (Exception e) {
            return null;
        }
    }

    static KubeApi available() {
        return available(Paths.get(SA_DIR));
    }

    /**
     * Why {@link #available(Path)} returned null, as the clause the caller prints after
     * "NOT VERIFIED --". Three cases are told apart because they need different responses:
     * nothing mounted (fine: the pod simply has no token), a file that is THERE but cannot be
     * read (a fault; the usual cause is a pod whose group does not match the volume's mode), and
     * credentials that are incomplete or empty.
     */
    static String unavailableReason(Path saDir) {
        Path tokenFile = saDir.resolve("token");
        Path nsFile = saDir.resolve("namespace");
        if (!Files.exists(tokenFile) && !Files.exists(nsFile)) {
            return "this pod has no service account token mounted "
                    + "(automountServiceAccountToken: false)";
        }
        for (Path f : new Path[] {tokenFile, nsFile}) {
            if (Files.exists(f) && !Files.isReadable(f)) {
                return "the service account file " + f + " exists but this process cannot read it "
                        + "(check that the pod's fsGroup matches the group the kube-api-access "
                        + "volume's defaultMode grants)";
            }
        }
        return "the service account credentials in " + saDir + " are incomplete or empty";
    }

    static String unavailableReason() {
        return unavailableReason(Paths.get(SA_DIR));
    }

    /**
     * The token to send with this request. Re-read from the file every time; if the file cannot
     * be read or is empty, fall back to the token read at startup (it was valid when read, and a
     * failed re-read must not turn a healthy check into a failed one).
     */
    private String currentToken() {
        try {
            String fresh = new String(Files.readAllBytes(tokenFile), StandardCharsets.UTF_8).trim();
            if (!fresh.isEmpty()) {
                return fresh;
            }
        } catch (Exception e) {
            // fall through to the startup token
        }
        return startupToken;
    }

    /** GET a namespaced PersistentVolumeClaim. Needs only the namespaced Role the chart ships. */
    Result getPvc(String name) {
        return get("/api/v1/namespaces/" + enc(namespace) + "/persistentvolumeclaims/" + enc(name),
                "persistentvolumeclaims");
    }

    private Result get(String path, String resource) {
        HttpURLConnection conn = null;
        try {
            URL url = new URL(base + path);
            conn = (HttpURLConnection) url.openConnection();
            if (conn instanceof HttpsURLConnection && socketFactory != null) {
                ((HttpsURLConnection) conn).setSSLSocketFactory(socketFactory);
            }
            conn.setRequestMethod("GET");
            conn.setRequestProperty("Authorization", "Bearer " + currentToken());
            conn.setRequestProperty("Accept", "application/json");
            conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
            conn.setReadTimeout(READ_TIMEOUT_MS);
            int code = conn.getResponseCode();
            String body = read(code >= 400 ? conn.getErrorStream() : conn.getInputStream());
            if (code == 200) {
                return Result.ok(body);
            }
            if (code == 401 || code == 403) {
                return Result.unavailable("RBAC does not permit `get` on " + resource
                        + " (HTTP " + code + "). The chart deliberately creates no ClusterRole"
                        + " (design D1.1b); grant this read out-of-band to enable the check.");
            }
            return Result.unavailable("HTTP " + code + " reading " + resource);
        } catch (Exception e) {
            return Result.unavailable("could not reach the Kubernetes API ("
                    + e.getClass().getSimpleName() + ": " + e.getMessage() + ")");
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    private static SSLSocketFactory trustFrom(Path caFile) throws Exception {
        try (InputStream in = Files.newInputStream(caFile)) {
            CertificateFactory cf = CertificateFactory.getInstance("X.509");
            Collection<? extends java.security.cert.Certificate> certs = cf.generateCertificates(in);
            KeyStore ks = KeyStore.getInstance(KeyStore.getDefaultType());
            ks.load(null, null);
            int i = 0;
            for (java.security.cert.Certificate c : certs) {
                ks.setCertificateEntry("ca-" + (i++), (X509Certificate) c);
            }
            TrustManagerFactory tmf =
                    TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
            tmf.init(ks);
            SSLContext ctx = SSLContext.getInstance("TLS");
            ctx.init(null, tmf.getTrustManagers(), null);
            return ctx.getSocketFactory();
        }
    }

    private static String read(InputStream in) throws IOException {
        if (in == null) {
            return "";
        }
        try (InputStream stream = in) {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = stream.read(buf)) > 0) {
                bos.write(buf, 0, n);
            }
            return new String(bos.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static String enc(String s) {
        // Resource names are RFC 1123 labels, so nothing here needs escaping -- but a name that
        // somehow contains a slash must not be able to walk to a different API path.
        return s == null ? "" : s.replace("/", "");
    }

    private static String env(String name, String dflt) {
        String v = System.getenv(name);
        return v == null || v.trim().isEmpty() ? dflt : v.trim();
    }

    /**
     * Three-way outcome. {@code verified} means the body is real; {@code unavailable} carries the
     * human-readable reason the check could not run and is NEVER a failure.
     */
    static final class Result {
        final boolean verified;
        final String body;
        final String reason;

        private Result(boolean verified, String body, String reason) {
            this.verified = verified;
            this.body = body;
            this.reason = reason;
        }

        static Result ok(String body) {
            return new Result(true, body, null);
        }

        static Result unavailable(String reason) {
            return new Result(false, null, reason);
        }
    }
}
