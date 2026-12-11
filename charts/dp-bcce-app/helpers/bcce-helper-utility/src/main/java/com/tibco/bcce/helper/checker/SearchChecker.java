package com.tibco.bcce.helper.checker;

import org.apache.http.Header;
import org.apache.http.HttpHost;
import org.apache.http.auth.AuthScope;
import org.apache.http.auth.UsernamePasswordCredentials;
import org.apache.http.client.CredentialsProvider;
import org.apache.http.impl.client.BasicCredentialsProvider;
import org.apache.http.conn.ssl.NoopHostnameVerifier;
import org.apache.http.message.BasicHeader;
import org.apache.http.ssl.SSLContextBuilder;
import org.elasticsearch.client.Request;
import org.elasticsearch.client.Response;
import org.elasticsearch.client.RestClient;
import org.elasticsearch.client.RestClientBuilder;

import javax.net.ssl.SSLContext;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.KeyFactory;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.spec.InvalidKeySpecException;
import java.security.spec.PKCS8EncodedKeySpec;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;

/**
 * Search engine connection checker for BCCE AuditSafe services
 * 
 * This utility validates Elasticsearch/OpenSearch connectivity before starting BCCE application containers.
 * Supports both Elasticsearch and OpenSearch with HTTP/HTTPS protocols.
 * 
 * Exit codes:
 * - 0: Search engine connection successful
 * - 1: Search engine connection failed or error occurred
 * 
 * @author TIBCO BCCE Team
 * @version 1.8.0
 */
public class SearchChecker {
    
    private static final int DEFAULT_TIMEOUT_SECONDS = 30;
    private static final int DEFAULT_RETRY_COUNT = 3;
    private static final int RETRY_DELAY_MS = 5000;

    // Internal placeholder KeyStore.setKeyEntry() password for the in-memory PKCS12 store —
    // never operator-facing, mirrors CMS/es9/ElasticSearchClient.java's own MTLS_KEY_PASSWORD.
    private static final char[] MTLS_KEY_PASSWORD = "bcce-helper-mtls-internal".toCharArray();
    
    public static void main(String[] args) {
        try {
            // Read configuration from environment variables or command-line arguments
            String searchType = getEnvOrArg("SEARCH_TYPE", args, 0, "elasticsearch");
            String schema = getEnvOrArg("SEARCH_SCHEMA", args, 1, "http");
            String host = getEnvOrArg("SEARCH_HOST", args, 2);
            int port = getIntEnvOrArg("SEARCH_PORT", args, 3, 9200);
            String username = getEnvOrArg("SEARCH_USERNAME", args, 4, "");
            // Plain text, end to end (BCCE-6042/BCCE-5989/5992) -- the chart emits
            // global.elasticsearch.password verbatim and CMSApplication.java no longer
            // decodes it; this checker must not either, or a real password gets silently
            // corrupted whenever it happens to be all-alphanumeric (indistinguishable from
            // base64 by the old heuristic below, now removed).
            String password = getEnvOrArg("SEARCH_PASSWORD", args, 5, "");
            int timeoutSeconds = getIntEnvOrArg("CONNECTION_TIMEOUT", args, 6, DEFAULT_TIMEOUT_SECONDS);
            int retryCount = getIntEnvOrArg("RETRY_COUNT", args, 7, DEFAULT_RETRY_COUNT);
            boolean sslVerify = getBooleanEnvOrArg("SSL_VERIFY", args, 8, true);
            // BCCE-6043 (R10-7): plain text, same convention as SEARCH_PASSWORD above — no decode.
            String apiKeyId = getEnvOrArg("SEARCH_API_KEY_ID", args, 9, "");
            String apiKey = getEnvOrArg("SEARCH_API_KEY", args, 10, "");
            // BCCE-5706 (design §3.6, R6-B1): a third credential input, mirroring the
            // apiKeyEncoded precedence CMS/es9/ElasticSearchClient.java's initializeClient()
            // already implements (design §3.2) — if set, used directly as the header value
            // and apiKeyId/apiKey above are ignored entirely.
            String apiKeyEncoded = getEnvOrArg("SEARCH_API_KEY_ENCODED", args, 11, "");
            // BCCE-5706 follow-up: mirrors CMS's own ElasticSearchClient.java mTLS support —
            // this checker previously built an SSLContext for trust only and never presented
            // a client certificate, so a server requiring one (client_authentication=required)
            // rejected it outright with "certificate_required" before CMS's own client, which
            // DOES support mTLS, ever got a chance to run.
            boolean mtlsEnabled = getBooleanEnvOrArg("SEARCH_MTLS_ENABLED", args, 12, false);
            String mtlsDir = getEnvOrArg("SEARCH_MTLS_DIR", args, 13, "");

            printHeader();
            System.out.println("Search Type: " + searchType);
            System.out.println("Host: " + host);
            System.out.println("Port: " + port);
            System.out.println("Schema: " + schema);
            boolean apiKeyMode = !apiKeyEncoded.isEmpty() || (!apiKeyId.isEmpty() && !apiKey.isEmpty());
            System.out.println("Auth Mode: " + (apiKeyMode ? "apiKey" : (username.isEmpty() ? "(none)" : "basic")));
            System.out.println("Username: " + (username.isEmpty() ? "(none)" : username));
            System.out.println("SSL Verification: " + (sslVerify ? "enabled" : "disabled"));
            System.out.println("mTLS: " + (mtlsEnabled ? "enabled (dir=" + mtlsDir + ")" : "disabled"));
            System.out.println("Connection timeout: " + timeoutSeconds + " seconds");
            System.out.println("Retry count: " + retryCount);
            System.out.println("========================================");
            System.out.println();
            
            // Attempt connection with retries
            boolean success = false;
            int attempt = 0;
            
            while (attempt < retryCount && !success) {
                attempt++;
                System.out.println("Connection attempt " + attempt + " of " + retryCount + "...");
                
                try {
                    Instant start = Instant.now();
                    success = testConnection(searchType, schema, host, port, username, password,
                                           apiKeyId, apiKey, apiKeyEncoded, timeoutSeconds, sslVerify,
                                           mtlsEnabled, mtlsDir);
                    Duration duration = Duration.between(start, Instant.now());
                    
                    if (success) {
                        System.out.println("✓ Search engine connection successful!");
                        System.out.println("✓ Connection established in " + duration.toMillis() + "ms");
                    }
                } catch (Exception e) {
                    System.err.println("✗ Connection attempt " + attempt + " failed");
                    System.err.println("  Error: " + e.getMessage());
                    
                    if (e.getCause() != null) {
                        System.err.println("  Cause: " + e.getCause().getMessage());
                    }
                    
                    if (attempt < retryCount) {
                        System.out.println("  Waiting " + (RETRY_DELAY_MS / 1000) + " seconds before retry...");
                        Thread.sleep(RETRY_DELAY_MS);
                        System.out.println();
                    }
                }
            }
            
            System.out.println("========================================");
            
            if (success) {
                System.out.println("Search engine connectivity check: PASSED");
                System.out.println("Application container can start safely.");
                System.out.println("========================================");
                System.exit(0);
            } else {
                System.err.println("Search engine connectivity check: FAILED");
                System.err.println("All " + retryCount + " connection attempts failed.");
                System.err.println("========================================");
                System.exit(1);
            }
            
        } catch (IllegalArgumentException e) {
            System.err.println("ERROR: Configuration error");
            System.err.println(e.getMessage());
            printUsage();
            System.exit(1);
        } catch (Exception e) {
            System.err.println("ERROR: Unexpected error occurred");
            System.err.println("Error message: " + e.getMessage());
            e.printStackTrace();
            System.exit(1);
        }
    }
    
    /**
     * Test search engine connection
     */
    private static boolean testConnection(String searchType, String schema, String host, int port,
                                         String username, String password, String apiKeyId, String apiKey,
                                         String apiKeyEncoded, int timeoutSeconds, boolean sslVerify,
                                         boolean mtlsEnabled, String mtlsDir) throws Exception {
        RestClient client = null;

        try {
            // Build HTTP host
            HttpHost httpHost = new HttpHost(host, port, schema);

            // BCCE-6043 (R10-7): prefer API-Key auth over Basic when apiKeyEncoded or both
            // apiKeyId/apiKey are present — mirrors CMS's own ElasticSearchClient noCert-arm
            // ordering (authMode checked first), so this probe authenticates the same way the
            // main container will. setDefaultHeaders is a RestClientBuilder-level call (unlike
            // the CredentialsProvider branch below, which is HttpAsyncClientBuilder-level) —
            // an empty array is a no-op.
            // BCCE-5706 (design §3.2/§3.6, R6-B1): same precedence as
            // CMS/es9/ElasticSearchClient.java's resolveApiKeyHeaderValue() — apiKeyEncoded,
            // if non-blank, IS the header value directly; otherwise fall back to the existing
            // concatenate-and-encode expression. Expressed as an OR/ternary rather than a
            // fallback branch, since this method builds the header in one place, not three.
            boolean apiKeyMode = !apiKeyEncoded.isEmpty() || (!apiKeyId.isEmpty() && !apiKey.isEmpty());
            String encoded = !apiKeyEncoded.isEmpty()
                    ? apiKeyEncoded
                    : Base64.getEncoder().encodeToString((apiKeyId + ":" + apiKey).getBytes(StandardCharsets.UTF_8));
            Header[] defaultHeaders = apiKeyMode
                    ? new Header[] { new BasicHeader("Authorization", "ApiKey " + encoded) }
                    : new Header[0];

            // Configure REST client builder
            RestClientBuilder builder = RestClient.builder(httpHost)
                .setDefaultHeaders(defaultHeaders)
                .setRequestConfigCallback(requestConfigBuilder ->
                    requestConfigBuilder
                        .setConnectTimeout(timeoutSeconds * 1000)
                        .setSocketTimeout(timeoutSeconds * 1000)
                        .setConnectionRequestTimeout(timeoutSeconds * 1000))
                .setHttpClientConfigCallback(httpClientBuilder -> {
                    // Add Basic authentication only when no API key is configured
                    if (!apiKeyMode && !username.isEmpty() && !password.isEmpty()) {
                        CredentialsProvider credentialsProvider = new BasicCredentialsProvider();
                        credentialsProvider.setCredentials(
                            AuthScope.ANY,
                            new UsernamePasswordCredentials(username, password)
                        );
                        httpClientBuilder.setDefaultCredentialsProvider(credentialsProvider);
                    }

                    // Configure SSL if HTTPS
                    if ("https".equalsIgnoreCase(schema)) {
                        try {
                            SSLContextBuilder sslBuilder = SSLContextBuilder.create()
                                .loadTrustMaterial(null, (chain, authType) -> true);
                            if (mtlsEnabled) {
                                sslBuilder.loadKeyMaterial(buildMtlsKeyStore(mtlsDir), MTLS_KEY_PASSWORD);
                            }
                            SSLContext sslContext = sslBuilder.build();
                            httpClientBuilder.setSSLContext(sslContext);

                            if (!sslVerify) {
                                httpClientBuilder.setSSLHostnameVerifier(NoopHostnameVerifier.INSTANCE);
                            }
                        } catch (Exception e) {
                            throw new RuntimeException("Failed to configure SSL", e);
                        }
                    }
                    
                    return httpClientBuilder;
                });
            
            client = builder.build();
            System.out.println("  ✓ REST client created");
            
            // Perform health check
            Request request = new Request("GET", "/_cluster/health");
            Response response = client.performRequest(request);
            
            int statusCode = response.getStatusLine().getStatusCode();
            System.out.println("  ✓ Health check request sent");
            System.out.println("  ✓ Response status: " + statusCode);
            
            if (statusCode == 200) {
                System.out.println("  ✓ Cluster is healthy");
                
                // Get cluster info
                Request infoRequest = new Request("GET", "/");
                Response infoResponse = client.performRequest(infoRequest);
                
                if (infoResponse.getStatusLine().getStatusCode() == 200) {
                    System.out.println("  ✓ Cluster info retrieved");
                }
                
                return true;
            } else {
                System.err.println("  ✗ Unexpected status code: " + statusCode);
                return false;
            }
            
        } finally {
            if (client != null) {
                try {
                    client.close();
                } catch (IOException e) {
                    // Ignore close errors
                }
            }
        }
    }
    
    /**
     * Build an in-memory PKCS12 KeyStore holding the mTLS client cert/key, mounted at
     * {@code <mtlsDir>/client.key} and {@code <mtlsDir>/client.crt} — same fixed filenames and
     * same mount as CMS/es9/ElasticSearchClient.java's buildSslContext().
     */
    private static KeyStore buildMtlsKeyStore(String mtlsDir) throws Exception {
        File keyFile = new File(mtlsDir, "client.key");
        File certFile = new File(mtlsDir, "client.crt");
        PrivateKey clientKey = loadPkcs8PrivateKey(keyFile);
        X509Certificate clientCert;
        try (InputStream is = new FileInputStream(certFile)) {
            clientCert = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(is);
        }
        KeyStore keyStore = KeyStore.getInstance("PKCS12");
        keyStore.load(null, null);
        keyStore.setKeyEntry("client", clientKey, MTLS_KEY_PASSWORD, new Certificate[] { clientCert });
        System.out.println("  ✓ mTLS client certificate loaded and presented | subject="
                + clientCert.getSubjectX500Principal().getName() + " | serialNumber=" + clientCert.getSerialNumber()
                + " | notAfter=" + clientCert.getNotAfter() + " | keyFile=" + keyFile + " | certFile=" + certFile);
        return keyStore;
    }

    /**
     * PKCS8 only, unencrypted, no password — same restriction and same error messages as
     * CMS/es9/ElasticSearchClient.java's loadPkcs8PrivateKey(), so an operator sees the same
     * guidance regardless of which component rejected the key.
     */
    private static PrivateKey loadPkcs8PrivateKey(File keyFile) throws Exception {
        String content = new String(Files.readAllBytes(keyFile.toPath()), StandardCharsets.UTF_8);
        if (content.contains("BEGIN RSA PRIVATE KEY")) {
            throw new IllegalStateException("BCCE: the mTLS client private key at " + keyFile
                    + " is in the legacy PKCS1 format (-----BEGIN RSA PRIVATE KEY-----), which is not "
                    + "supported — only unencrypted PKCS8 is. Convert it with: "
                    + "openssl pkcs8 -topk8 -nocrypt -in <old.key> -out <new.key>");
        }
        if (content.contains("BEGIN ENCRYPTED PRIVATE KEY")) {
            throw new IllegalStateException("BCCE: the mTLS client private key at " + keyFile
                    + " is an ENCRYPTED PKCS8 key, which is not supported — no password field is exposed "
                    + "for it. Supply an unencrypted PKCS8 key; the Kubernetes Secret's own access control "
                    + "is the protection layer, not a second password on the key.");
        }
        String pem = content.replace("-----BEGIN PRIVATE KEY-----", "")
                .replace("-----END PRIVATE KEY-----", "")
                .replaceAll("\\s", "");
        byte[] der = Base64.getDecoder().decode(pem);
        PKCS8EncodedKeySpec spec = new PKCS8EncodedKeySpec(der);
        for (String algorithm : new String[] { "RSA", "EC" }) {
            try {
                return KeyFactory.getInstance(algorithm).generatePrivate(spec);
            } catch (InvalidKeySpecException ignored) {
                // try the next algorithm
            }
        }
        throw new IllegalStateException("BCCE: the mTLS client private key at " + keyFile
                + " is PKCS8 but neither RSA nor EC — unsupported key algorithm.");
    }

    /**
     * Get environment variable or command-line argument
     */
    private static String getEnvOrArg(String envName, String[] args, int argIndex) {
        String value = System.getenv(envName);
        if (value == null && args.length > argIndex) {
            value = args[argIndex];
        }
        if (value == null || value.trim().isEmpty()) {
            throw new IllegalArgumentException("Missing required parameter: " + envName);
        }
        return value;
    }
    
    /**
     * Get environment variable or command-line argument with default value
     */
    private static String getEnvOrArg(String envName, String[] args, int argIndex, String defaultValue) {
        String value = System.getenv(envName);
        if (value == null && args.length > argIndex) {
            value = args[argIndex];
        }
        return (value == null || value.trim().isEmpty()) ? defaultValue : value;
    }
    
    /**
     * Get integer environment variable or command-line argument
     */
    private static int getIntEnvOrArg(String envName, String[] args, int argIndex, int defaultValue) {
        String value = getEnvOrArg(envName, args, argIndex, String.valueOf(defaultValue));
        try {
            return Integer.parseInt(value);
        } catch (NumberFormatException e) {
            return defaultValue;
        }
    }
    
    /**
     * Get boolean environment variable or command-line argument
     */
    private static boolean getBooleanEnvOrArg(String envName, String[] args, int argIndex, boolean defaultValue) {
        String value = getEnvOrArg(envName, args, argIndex, String.valueOf(defaultValue));
        return Boolean.parseBoolean(value);
    }
    
    private static void printHeader() {
        System.out.println("========================================");
        System.out.println("BCCE Search Engine Connection Checker");
        System.out.println("Version: 1.8.0");
        System.out.println("========================================");
    }
    
    private static void printUsage() {
        System.out.println();
        System.out.println("Usage: SearchChecker");
        System.out.println();
        System.out.println("Environment Variables:");
        System.out.println("  SEARCH_TYPE           - Search engine type (elasticsearch or opensearch). Not used with the");
        System.out.println("                          rdbms transaction store: the chart never runs this check there.");
        System.out.println("  SEARCH_SCHEMA         - Connection schema (http or https)");
        System.out.println("  SEARCH_HOST           - Search engine host (required)");
        System.out.println("  SEARCH_PORT           - Search engine port (default: 9200)");
        System.out.println("  SEARCH_USERNAME       - Username for authentication (optional)");
        System.out.println("  SEARCH_PASSWORD       - Password for authentication (optional, plain text)");
        System.out.println("  SEARCH_API_KEY_ID     - API-Key id (optional; BCCE-6043, ES9 authMode=apiKey)");
        System.out.println("  SEARCH_API_KEY        - API-Key secret (optional; takes precedence over SEARCH_USERNAME/SEARCH_PASSWORD when both are set)");
        System.out.println("  SEARCH_API_KEY_ENCODED - Pre-encoded API-Key token (optional; BCCE-5706 — takes precedence over SEARCH_API_KEY_ID/SEARCH_API_KEY when set)");
        System.out.println("  SEARCH_MTLS_ENABLED   - Present a client cert during the TLS handshake (optional, default: false)");
        System.out.println("  SEARCH_MTLS_DIR       - Directory containing client.key (unencrypted PKCS8) and client.crt (required when SEARCH_MTLS_ENABLED=true)");
        System.out.println("  CONNECTION_TIMEOUT    - Connection timeout in seconds (default: 30)");
        System.out.println("  RETRY_COUNT           - Number of retry attempts (default: 3)");
        System.out.println("  SSL_VERIFY            - Enable SSL hostname verification (default: true)");
        System.out.println();
    }
}
