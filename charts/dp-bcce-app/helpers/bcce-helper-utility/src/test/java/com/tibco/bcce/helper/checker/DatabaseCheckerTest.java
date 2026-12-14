package com.tibco.bcce.helper.checker;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Comparator;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

import javax.tools.JavaCompiler;
import javax.tools.ToolProvider;

import org.junit.Test;

/**
 * Tests for the no-driver diagnostic.
 *
 * <p>EACH CASE FORKS A REAL JVM, for the same reason {@link StorageCheckerTest} does: the exit
 * code is the contract and {@code main} calls {@code System.exit}. Forking also gives this suite
 * the one condition it is actually about -- a JVM whose classpath carries NO JDBC driver. That
 * is now the project's own runtime classpath, because an earlier change removed the four
 * {@code implementation} dependencies, so the fork reproduces the shipped image exactly rather
 * than simulating it.
 *
 * <p>The AC-5 fields come from environment variables that {@code bcce-helper-utility.sh} exports
 * (BCCE_DRIVER_SEARCH, BCCE_DRIVER_CP) and that the chart renders (BCCE_INSTALL_MODE). These
 * tests set them directly, which is what lets them assert the message without a container.
 */
public class DatabaseCheckerTest {

    private static final int EXIT_CHECK_FAILED = 1;

    private static final String HEADLINE = "NO JDBC DRIVER ON THE CLASSPATH";
    private static final String JAVA_JAR_NOTE = "this process was launched with 'java -jar'";

    private static final String RUNG_1 =
            "/app/drivers/*.jar  (standalone: build/config/configuration.properties download_dir)";
    private static final String RUNG_2 =
            "/app/artifacts/supplements/*/   (cp: global.supplements[])";

    // ---------------------------------------------------------------------------------
    // AC 5 -- the probe FAILS, and the message is the signal
    // ---------------------------------------------------------------------------------

    @Test
    public void should_exit1_when_noDriverIsOnTheClasspath() throws Exception {
        Result r = run(mysqlEnv(RUNG_1 + "\n" + RUNG_2, ""));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("AC-5 headline missing:\n" + r, r.all().contains(HEADLINE));
    }

    @Test
    public void should_nameTheDatabaseTypeAndDriverClass_when_noDriverIsFound() throws Exception {
        Result r = run(mysqlEnv(RUNG_1 + "\n" + RUNG_2, ""));
        assertTrue("database type missing:\n" + r,
                r.all().contains("database type detected : MYSQL"));
        assertTrue("driver class missing:\n" + r,
                r.all().contains("driver class required  : com.mysql.cj.jdbc.Driver"));
    }

    /**
     * AC 5 says "every directory searched", so both rungs the wrapper reports must survive into
     * the message -- not just the first line of a multi-line value.
     */
    @Test
    public void should_listEverySearchedDirectory_when_theWrapperReportedMoreThanOne() throws Exception {
        Result r = run(mysqlEnv(RUNG_1 + "\n" + RUNG_2, ""));
        assertTrue("rung 1 missing:\n" + r, r.all().contains(RUNG_1));
        assertTrue("rung 2 missing:\n" + r, r.all().contains(RUNG_2));
    }

    @Test
    public void should_reportTheInstallModeRemedy_when_theChartRenderedTheMode() throws Exception {
        Result r = run(mysqlEnv(RUNG_1, ""));
        assertTrue("install mode missing:\n" + r, r.all().contains("install mode           : cp"));
        assertTrue("cp remedy missing:\n" + r,
                r.all().contains("add a JDBC driver to this instance's supplements"));
        assertTrue("standalone remedy missing:\n" + r,
                r.all().contains("REBUILD the helper image"));
    }

    /**
     * The failure this ticket is really about: a bundle WAS mounted and unpacked, but holds no
     * driver for this database. "(none)" is what tells that apart from "jars were found".
     */
    @Test
    public void should_sayNone_when_noJarReachedTheClasspath() throws Exception {
        Result r = run(mysqlEnv(RUNG_1 + "\n" + RUNG_2, ""));
        assertTrue("'(none)' missing:\n" + r,
                r.all().contains("jars placed on the classpath : (none)"));
    }

    @Test
    public void should_listTheFoundJars_when_theWrapperLoadedSomeButNotThisDriver() throws Exception {
        String found = "/tmp/bcce-drivers/supplements/jars/ojdbc8-21.1.0.0.jar\n"
                     + "/tmp/bcce-drivers/supplements/jars/fesi-1.1.5.jar";
        Result r = run(mysqlEnv(RUNG_2, found));
        assertTrue("found jars not listed:\n" + r, r.all().contains("ojdbc8-21.1.0.0.jar"));
        assertTrue("found jars not listed:\n" + r, r.all().contains("fesi-1.1.5.jar"));
        assertFalse("'(none)' printed while jars were reported:\n" + r,
                r.all().contains("jars placed on the classpath : (none)"));
    }

    /**
     * AC 5, the explicit prohibition: no ClassNotFoundException stack trace as the primary
     * signal. The DriverNotFoundException is constructed WITHOUT a cause precisely so that
     * nothing downstream can print the chain.
     */
    @Test
    public void should_notPrintAClassNotFoundStackTrace_when_noDriverIsFound() throws Exception {
        Result r = run(mysqlEnv(RUNG_1 + "\n" + RUNG_2, ""));
        assertFalse("ClassNotFoundException leaked into the output:\n" + r,
                r.all().contains("ClassNotFoundException"));
        assertFalse("a stack trace leaked into the output:\n" + r,
                r.all().contains("\tat com.tibco.bcce"));
    }

    // ---------------------------------------------------------------------------------
    // D11's residual trap -- a `java -jar` call site has no driver classpath at all
    // ---------------------------------------------------------------------------------

    @Test
    public void should_nameTheJavaJarLaunchForm_when_theWrapperDidNotExportItsSearch() throws Exception {
        Map<String, String> e = mysqlEnv(null, null);
        Result r = run(e);
        assertTrue("the java -jar note is the whole D11 mitigation and is missing:\n" + r,
                r.all().contains(JAVA_JAR_NOTE));
        assertTrue("the wrapper should be named as the remedy:\n" + r,
                r.all().contains("/app/bcce-helper-utility.sh"));
    }

    /**
     * CONTROL for the case above. Without it, a note printed unconditionally would pass that
     * test while telling every wrapper-launched container it was started with `java -jar`.
     */
    @Test
    public void should_notNameTheJavaJarLaunchForm_when_theWrapperDidExportItsSearch() throws Exception {
        Result r = run(mysqlEnv(RUNG_1 + "\n" + RUNG_2, ""));
        assertFalse("the java -jar note fired for a wrapper-launched process:\n" + r,
                r.all().contains(JAVA_JAR_NOTE));
    }

    // ---------------------------------------------------------------------------------
    // CONTROL -- the new catch clause must not swallow the other failure paths
    // ---------------------------------------------------------------------------------

    /**
     * A URL of an unsupported shape fails in detectDatabaseType, BEFORE any driver is looked
     * for. If this printed the AC-5 diagnostic it would mean the new handler had captured the
     * configuration-error path too, and every malformed URL would be reported as a missing
     * driver.
     */
    @Test
    public void should_keepTheConfigurationErrorPath_when_theUrlIsNotASupportedDatabase() throws Exception {
        Map<String, String> e = mysqlEnv(RUNG_1, "");
        e.put("DATABASE_URL", "jdbc:bogusdb://localhost:1234/bcce");
        Result r = run(e);
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("the real cause is no longer reported:\n" + r,
                r.all().contains("Unsupported database type in JDBC URL"));
        assertFalse("the driver diagnostic fired for a URL that never reached registerDriver:\n" + r,
                r.all().contains(HEADLINE));
    }

    // ---------------------------------------------------------------------------------
    // BCCE-4742 (M-1) -- a failed connection prints its CAUSE CHAIN, not only the top message
    // ---------------------------------------------------------------------------------
    //
    // MEASURED against MySQL 8.4 / 8.0 with mysql-connector-j 26.10.0 at sslMode=VERIFY_CA: a
    // server certificate the truststore does not trust fails with "Communications link failure"
    // as the ONLY text the probe printed; the PKIX reason was only in the cause chain. These cases
    // need a driver that FAILS in that shape, and the fork's own classpath deliberately has no
    // driver at all (see the class javadoc) -- so a stub is compiled into a temporary directory
    // and appended to the fork's classpath for these cases ONLY. Every case above still runs
    // on a classpath with no driver, exactly as before.

    /** The outermost message, as Connector/J phrases it. */
    private static final String TOP = "Communications link failure";
    /** The real reason, one cause down -- the line the probe used to drop. */
    private static final String PKIX =
            "PKIX path building failed: unable to find valid certification path to requested target";
    /** Its root, two causes down. */
    private static final String ROOT = "unable to find valid certification path to requested target (root)";
    /** A second line inside the cause's message; only each cause's FIRST line may be printed. */
    private static final String SECOND_LINE = "SECOND-LINE-MUST-NOT-BE-PRINTED";
    /** A placeholder, not a credential: the value a cause message must never print. */
    private static final String STUB_PASSWORD = "STUB-PASSWORD-MUST-BE-MASKED";

    @Test
    public void should_printTheWrappedCause_when_theConnectionFailsBehindAGenericMessage() throws Exception {
        Result r = runWithStubDriver(stubEnv("pkix"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("the PKIX cause one level down was not printed:\n" + r,
                r.err.contains("Caused by: SSLHandshakeException: " + PKIX));
        assertTrue("the root cause two levels down was not printed:\n" + r,
                r.err.contains("Caused by: CertPathBuilderException: " + ROOT));
    }

    @Test
    public void should_printTheCausesOutermostFirst() throws Exception {
        Result r = runWithStubDriver(stubEnv("pkix"));
        int tls = r.err.indexOf("Caused by: SSLHandshakeException");
        int root = r.err.indexOf("Caused by: CertPathBuilderException");
        assertTrue("both causes must be printed:\n" + r, tls >= 0 && root >= 0);
        assertTrue("causes must be printed outermost first:\n" + r, tls < root);
    }

    @Test
    public void should_printOnlyTheFirstLineOfEachCause() throws Exception {
        Result r = runWithStubDriver(stubEnv("pkix"));
        assertTrue("the cause line is missing:\n" + r, r.err.contains(PKIX));
        assertFalse("a cause's second message line was printed:\n" + r, r.all().contains(SECOND_LINE));
    }

    /**
     * CONTROL for the three cases above: the lines the probe printed before BCCE-4742 are all
     * still there, and the exit code is still the contract. A chain printer that replaced them
     * would pass the cases above while losing the SQLState operators already search for.
     */
    @Test
    public void should_keepTheTopMessageSqlStateAndErrorCode_when_printingTheChain() throws Exception {
        Result r = runWithStubDriver(stubEnv("pkix"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("top message missing:\n" + r, r.err.contains("Error: " + TOP));
        assertTrue("SQLState missing:\n" + r, r.err.contains("SQLState: 08S01"));
        assertTrue("error code missing:\n" + r, r.err.contains("Error Code: 0"));
        assertTrue("verdict missing:\n" + r, r.err.contains("Database connectivity check: FAILED"));
    }

    /** A cause cycle (A -> B -> A) must terminate, and print each member once. */
    @Test
    public void should_printEachCauseOnce_when_theCauseChainCycles() throws Exception {
        Result r = runWithStubDriver(stubEnv("cycle"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertEquals("cycle member A:\n" + r, 1, count(r.err, "Caused by: Loop: cycle-A"));
        assertEquals("cycle member B:\n" + r, 1, count(r.err, "Caused by: Loop: cycle-B"));
    }

    /**
     * A pathological chain is bounded at EXACTLY 10 causes, and the truncation is SAID, with the
     * count, rather than silent. Pinned exactly: "fewer than 50" would also pass a bound of 49.
     */
    @Test
    public void should_printExactlyTenCausesAndCountTheRest_when_theCauseChainIsVeryDeep() throws Exception {
        Result r = runWithStubDriver(stubEnv("deep"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertEquals("the chain must be bounded at exactly 10 causes:\n" + r,
                10, count(r.err, "Caused by: IllegalStateException: depth-"));
        assertTrue("the first ten must be the OUTERMOST ten:\n" + r,
                r.err.contains("Caused by: IllegalStateException: depth-10\n")
                        || r.err.contains("Caused by: IllegalStateException: depth-10\r\n"));
        assertFalse("depth-11 is past the bound and must not print:\n" + r,
                r.err.contains("Caused by: IllegalStateException: depth-11"));
        assertTrue("the truncation must be reported with its count:\n" + r,
                r.err.contains("Caused by: ... 40 further cause(s) omitted"));
    }

    /** One cause line is cut at 300 characters plus "...", so a driver's essay cannot flood the log. */
    @Test
    public void should_cutACauseLineAt300Characters_when_itsMessageIsLonger() throws Exception {
        Result r = runWithStubDriver(stubEnv("long"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        Matcher m = Pattern.compile("(?m)^  Caused by: (RuntimeException: LONG-x*\\.\\.\\.)\\r?$").matcher(r.err);
        assertTrue("no cut cause line was printed:\n" + r, m.find());
        assertEquals("the cut line must be 300 characters plus '...':\n" + r, 303, m.group(1).length());
    }

    /** A cause with no message prints its class name alone -- not "null", not a trailing ": ". */
    @Test
    public void should_printTheClassNameAlone_when_aCauseHasNoMessage() throws Exception {
        Result r = runWithStubDriver(stubEnv("nullmsg"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("the message-less cause did not print as its bare class name:\n" + r,
                Pattern.compile("(?m)^  Caused by: UnsupportedOperationException\\r?$").matcher(r.err).find());
        assertFalse("'null' was printed for a missing message:\n" + r,
                r.err.contains("UnsupportedOperationException: null"));
    }

    /**
     * Some drivers quote the URL in a cause message, and a standalone URL may carry
     * {@code password=}. The cause lines go through maskPassword, like the header's URL line.
     */
    @Test
    public void should_maskAPassword_when_aCauseMessageQuotesTheUrl() throws Exception {
        Result r = runWithStubDriver(stubEnv("secret"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("the cause line is missing:\n" + r, r.err.contains("Caused by: SQLException: Malformed URL"));
        assertFalse("a password from a cause message was printed:\n" + r, r.all().contains(STUB_PASSWORD));
        assertTrue("the masked form is missing:\n" + r, r.err.contains("password=****"));
    }

    /**
     * The TOP-level message gets the same treatment as the cause lines: a driver that quotes a
     * standalone URL carrying {@code password=} in the exception it throws must not print it.
     */
    @Test
    public void should_maskAPassword_when_theTopLevelMessageQuotesTheUrl() throws Exception {
        Result r = runWithStubDriver(stubEnv("topsecret"));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("the top-level Error line is missing:\n" + r, r.err.contains("Error: Malformed URL"));
        assertFalse("a password from the top-level message was printed:\n" + r, r.all().contains(STUB_PASSWORD));
        assertTrue("the masked form is missing:\n" + r, r.err.contains("password=****"));
    }

    /**
     * A driver that fails like Connector/J does on an untrusted certificate. Compiled from source
     * at test time, into a directory only {@link #runWithStubDriver} puts on a classpath.
     * The mode is the URL's host: pkix | cycle | deep | long | nullmsg | secret | topsecret.
     */
    private static final String STUB_DRIVER_SOURCE = String.join("\n",
            "package com.mysql.cj.jdbc;",
            "public class Driver implements java.sql.Driver {",
            "  static {",
            "    try { java.sql.DriverManager.registerDriver(new Driver()); }",
            "    catch (java.sql.SQLException e) { throw new ExceptionInInitializerError(e); }",
            "  }",
            "  static final class Loop extends Exception {",
            "    Throwable next;",
            "    Loop(String m) { super(m); }",
            "    @Override public synchronized Throwable getCause() { return next; }",
            "  }",
            "  public java.sql.Connection connect(String url, java.util.Properties info) throws java.sql.SQLException {",
            "    if (!acceptsURL(url)) { return null; }",
            "    if (url.contains(\"//topsecret\")) {",
            "      throw new java.sql.SQLException(\"Malformed URL jdbc:mysql://db:3306/bcce?user=u&password="
                    + STUB_PASSWORD + "&sslMode=VERIFY_CA\", \"08001\", 0);",
            "    }",
            "    Throwable cause;",
            "    if (url.contains(\"//cycle\")) {",
            "      Loop a = new Loop(\"cycle-A\"); Loop b = new Loop(\"cycle-B\");",
            "      a.next = b; b.next = a; cause = a;",
            "    } else if (url.contains(\"//long\")) {",
            "      cause = new RuntimeException(\"LONG-\" + \"x\".repeat(395));",
            "    } else if (url.contains(\"//nullmsg\")) {",
            "      cause = new UnsupportedOperationException((String) null);",
            "    } else if (url.contains(\"//secret\")) {",
            "      cause = new java.sql.SQLException(\"Malformed URL jdbc:mysql://db:3306/bcce?user=u&password="
                    + STUB_PASSWORD + "&sslMode=VERIFY_CA\");",
            "    } else if (url.contains(\"//deep\")) {",
            "      Throwable t = null;",
            "      for (int i = 50; i >= 1; i--) { t = new IllegalStateException(\"depth-\" + i, t); }",
            "      cause = t;",
            "    } else {",
            "      java.security.cert.CertPathBuilderException root =",
            "          new java.security.cert.CertPathBuilderException(\"" + ROOT + "\");",
            "      javax.net.ssl.SSLHandshakeException tls =",
            "          new javax.net.ssl.SSLHandshakeException(\"" + PKIX + "\\n" + SECOND_LINE + "\");",
            "      tls.initCause(root);",
            "      cause = tls;",
            "    }",
            "    throw new java.sql.SQLException(\"" + TOP
                    + "\\n\\nThe last packet sent successfully to the server was 0 milliseconds ago.\",",
            "        \"08S01\", 0, cause);",
            "  }",
            "  public boolean acceptsURL(String url) { return url != null && url.startsWith(\"jdbc:mysql:\"); }",
            "  public java.sql.DriverPropertyInfo[] getPropertyInfo(String u, java.util.Properties i) {",
            "    return new java.sql.DriverPropertyInfo[0];",
            "  }",
            "  public int getMajorVersion() { return 0; }",
            "  public int getMinorVersion() { return 0; }",
            "  public boolean jdbcCompliant() { return false; }",
            "  public java.util.logging.Logger getParentLogger() {",
            "    return java.util.logging.Logger.getLogger(\"stub\");",
            "  }",
            "}",
            "");

    private static Map<String, String> stubEnv(String mode) {
        Map<String, String> e = mysqlEnv(RUNG_1, "");
        e.put("DATABASE_URL", "jdbc:mysql://" + mode + ":3306/bcce?sslMode=VERIFY_CA");
        return e;
    }

    private static Result runWithStubDriver(Map<String, String> environment) throws Exception {
        Path dir = Files.createTempDirectory("bcce-stub-driver");
        try {
            Path src = dir.resolve("src/com/mysql/cj/jdbc/Driver.java");
            Files.createDirectories(src.getParent());
            Files.write(src, STUB_DRIVER_SOURCE.getBytes(StandardCharsets.UTF_8));
            Path classes = Files.createDirectories(dir.resolve("classes"));
            JavaCompiler javac = ToolProvider.getSystemJavaCompiler();
            if (javac == null) {
                throw new AssertionError("no system Java compiler: these cases need a JDK, not a JRE");
            }
            ByteArrayOutputStream diag = new ByteArrayOutputStream();
            int rc = javac.run(null, diag, diag, "-d", classes.toString(), src.toString());
            if (rc != 0) {
                throw new AssertionError("the stub driver did not compile:\n" + diag);
            }
            return run(environment, classes.toString());
        } finally {
            try (Stream<Path> walk = Files.walk(dir)) {
                walk.sorted(Comparator.reverseOrder()).map(Path::toFile).forEach(File::delete);
            }
        }
    }

    private static int count(String haystack, String needle) {
        Matcher m = Pattern.compile(Pattern.quote(needle)).matcher(haystack);
        int n = 0;
        while (m.find()) {
            n++;
        }
        return n;
    }

    // ---------------------------------------------------------------------------------
    // Harness -- same shape as StorageCheckerTest
    // ---------------------------------------------------------------------------------

    /**
     * @param search what the wrapper reported as searched; {@code null} means "the wrapper did
     *               not run", i.e. the `java -jar` case
     * @param found  what the wrapper put on the classpath; {@code null} means the same
     */
    private static Map<String, String> mysqlEnv(String search, String found) {
        Map<String, String> e = new HashMap<>();
        e.put("CHECK_TYPE", "database");
        e.put("DATABASE_URL", "jdbc:mysql://127.0.0.1:3306/bcce");
        e.put("DATABASE_USERNAME", "bcce");
        e.put("DATABASE_PASSWORD", "bcce");
        e.put("RETRY_COUNT", "1");
        e.put("CONNECTION_TIMEOUT", "5");
        e.put("BCCE_INSTALL_MODE", "cp");
        if (search != null) {
            e.put("BCCE_DRIVER_SEARCH", search);
        }
        if (found != null) {
            e.put("BCCE_DRIVER_CP", found);
        }
        return e;
    }

    private static Result run(Map<String, String> environment) throws Exception {
        return run(environment, null);
    }

    /** @param extraClasspath appended to the fork's classpath; {@code null} for none */
    private static Result run(Map<String, String> environment, String extraClasspath) throws Exception {
        String cp = System.getProperty("bcce.test.classpath", System.getProperty("java.class.path"));
        if (extraClasspath != null) {
            cp = cp + File.pathSeparator + extraClasspath;
        }
        String java = Paths.get(System.getProperty("java.home"), "bin", "java").toString();
        ProcessBuilder pb = new ProcessBuilder(java, "-cp", cp,
                "com.tibco.bcce.helper.HelperUtility");
        pb.environment().clear();
        pb.environment().putAll(environment);
        pb.redirectErrorStream(false);

        Process p = pb.start();
        String out = drain(p.getInputStream());
        String err = drain(p.getErrorStream());
        if (!p.waitFor(60, TimeUnit.SECONDS)) {
            p.destroyForcibly();
            throw new AssertionError("DatabaseChecker did not terminate within 60s");
        }
        return new Result(p.exitValue(), out, err);
    }

    private static String drain(InputStream in) throws IOException {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) > 0) {
            bos.write(buf, 0, n);
        }
        return new String(bos.toByteArray(), StandardCharsets.UTF_8);
    }

    private static final class Result {
        final int exitCode;
        final String out;
        final String err;

        Result(int exitCode, String out, String err) {
            this.exitCode = exitCode;
            this.out = out;
            this.err = err;
        }

        String all() {
            return out + "\n" + err;
        }

        @Override
        public String toString() {
            return "exit=" + exitCode + "\n--- stdout ---\n" + out + "--- stderr ---\n" + err;
        }
    }
}
