package com.tibco.bcce.helper.checker;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

/**
 * Tests for {@link StorageChecker}, and the first tests in this project.
 *
 * <p>EACH CASE FORKS A REAL JVM. The exit code IS the contract -- 0 pass, 1 check failed,
 * 2 usage error -- and an init container's whole behaviour is "what did the process return
 * and what did it print". Calling {@code main} in-process would either kill the test JVM on
 * {@code System.exit} or require a SecurityManager, which Java 17 refuses without a launch
 * flag. Forking tests the thing that actually runs in the container, including the dispatch
 * through {@link com.tibco.bcce.helper.HelperUtility}.
 */
public class StorageCheckerTest {

    private static final int EXIT_OK = 0;
    private static final int EXIT_CHECK_FAILED = 1;
    private static final int EXIT_USAGE = 2;

    /**
     * The failure line is a deliverable in its own right, so it is asserted by shape rather
     * than by "something failed". This is the hostPath arm, verbatim from design D3.5:
     * STORAGE FAIL <path>: not writable. effective uid=1100 gid=2000 groups=[2000,3000];
     * dir owner=0:0 (root:root) mode=0755.
     * Fix: chown 1100:2000 && chmod 2775 &lt;hostPath&gt; on every node, or use storage.mode=pvc.
     */
    private static final Pattern HOSTPATH_FAILURE_LINE = Pattern.compile(
            "^STORAGE FAIL \\S+: not writable\\. "
          + "effective uid=\\d+ gid=\\d+ groups=\\[[0-9,]*\\]; "
          + "dir owner=\\d+:\\d+ \\([^:]+:[^)]+\\) mode=0[0-7]{3,4}\\. "
          + "Fix: chown \\d+:\\d+ && chmod 2775 <hostPath> on every node, "
          + "or use storage\\.mode=pvc\\.$",
            Pattern.MULTILINE);

    @Rule
    public TemporaryFolder tmp = new TemporaryFolder();

    // ---------------------------------------------------------------------------------
    // The happy path
    // ---------------------------------------------------------------------------------

    @Test
    public void should_exit0_when_directoryIsWritable() throws Exception {
        File dir = tmp.newFolder("writable");
        Result r = run(env("hostPath", dir.getAbsolutePath()));
        assertEquals(r.toString(), EXIT_OK, r.exitCode);
        assertTrue(r.toString(), r.out.contains("STORAGE OK"));
    }

    @Test
    public void should_writeOkToResultFile_when_checkPasses() throws Exception {
        File dir = tmp.newFolder("result-ok");
        Path resultFile = tmp.newFile("result-ok.txt").toPath();
        Map<String, String> e = env("hostPath", dir.getAbsolutePath());
        e.put("RESULT_FILE", resultFile.toString());
        Result r = run(e);
        assertEquals(r.toString(), EXIT_OK, r.exitCode);
        assertEquals("OK", new String(Files.readAllBytes(resultFile), StandardCharsets.UTF_8));
    }

    // ---------------------------------------------------------------------------------
    // H0 -- the defect this checker exists for
    // ---------------------------------------------------------------------------------

    @Test
    public void should_exit1WithTheDiagnosisLine_when_directoryIsNotWritable() throws Exception {
        assumeTrue("root can write anywhere, so this case cannot be reproduced as root",
                !isRoot());
        File dir = unwritableDir("h0");
        Result r = run(env("hostPath", dir.getAbsolutePath()));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("failure line missing or reshaped:\n" + r,
                HOSTPATH_FAILURE_LINE.matcher(r.all()).find());
    }

    /**
     * The exact H0 shape -- a root:root 0755 directory, which is what a hostPath
     * {@code DirectoryOrCreate} volume looks like to a 1100:2000 process. Uses a real one
     * from the host rather than fabricating it, because fabricating it needs root.
     */
    @Test
    public void should_reportRootRoot0755_when_theDirectoryIsTheHostPathDefaultShape() throws Exception {
        assumeTrue("no root:root 0755 directory available to borrow", !isRoot());
        Path candidate = firstRootOwned0755Dir();
        assumeTrue("no root:root 0755 directory available to borrow", candidate != null);

        Result r = run(env("hostPath", candidate.toString()));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("owner/mode not reported as root:root 0755:\n" + r,
                r.all().contains("dir owner=0:0 (root:root) mode=0755"));
        assertTrue("the fix clause is the deliverable and is missing:\n" + r,
                r.all().contains("Fix: chown ")
                        && r.all().contains("&& chmod 2775 <hostPath> on every node, "
                                + "or use storage.mode=pvc."));
    }

    @Test
    public void should_notCreateTheStoreRoot_when_itIsMissing() throws Exception {
        Path missing = tmp.getRoot().toPath().resolve("never-mounted").resolve("deeper");
        Result r = run(env("hostPath", missing.toString()));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue(r.toString(), r.all().contains("does not exist"));
        assertFalse("a missing store root must NEVER be created -- that would silently put "
                + "the data on the container's own filesystem", Files.exists(missing));
        assertTrue("the nearest existing ancestor should be reported for diagnosis:\n" + r,
                r.all().contains("nearest existing "));
    }

    @Test
    public void should_exit1_when_pathIsAFileNotADirectory() throws Exception {
        File file = tmp.newFile("not-a-dir");
        Result r = run(env("hostPath", file.getAbsolutePath()));
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue(r.toString(), r.all().contains("is not a directory"));
    }

    // ---------------------------------------------------------------------------------
    // REQUIRE_SUBDIRS / CREATE_MISSING -- what replaced init-edi-dirs
    // ---------------------------------------------------------------------------------

    @Test
    public void should_createTheSixEdiSubdirs_when_createMissingIsTrue() throws Exception {
        File dir = tmp.newFolder("edi-create");
        Map<String, String> e = env("hostPath", dir.getAbsolutePath());
        e.put("REQUIRE_SUBDIRS", "controlfiles,datafiles,guidelines,jobs,maps,retainjobs");
        e.put("CREATE_MISSING", "true");
        Result r = run(e);
        assertEquals(r.toString(), EXIT_OK, r.exitCode);
        for (String name : new String[] {
                "controlfiles", "datafiles", "guidelines", "jobs", "maps", "retainjobs" }) {
            assertTrue("missing subdirectory " + name + "\n" + r,
                    Files.isDirectory(dir.toPath().resolve(name)));
        }
    }

    @Test
    public void should_exit1AndCreateNothing_when_subdirsMissingAndCreateMissingIsDefault()
            throws Exception {
        File dir = tmp.newFolder("edi-nocreate");
        Map<String, String> e = env("hostPath", dir.getAbsolutePath());
        e.put("REQUIRE_SUBDIRS", "jobs,maps");
        Result r = run(e);
        assertEquals(r.toString(), EXIT_CHECK_FAILED, r.exitCode);
        assertTrue(r.toString(), r.all().contains("CREATE_MISSING=false"));
        assertFalse("CREATE_MISSING defaults to false: a checker observes by default",
                Files.exists(dir.toPath().resolve("jobs")));
    }

    @Test
    public void should_beIdempotent_when_subdirsAlreadyExist() throws Exception {
        File dir = tmp.newFolder("edi-idempotent");
        Files.createDirectory(dir.toPath().resolve("jobs"));
        Map<String, String> e = env("hostPath", dir.getAbsolutePath());
        e.put("REQUIRE_SUBDIRS", "jobs,maps");
        e.put("CREATE_MISSING", "true");
        assertEquals(EXIT_OK, run(e).exitCode);
        assertEquals("a second run must be a no-op -- both bcce-is and fsrest run this "
                + "against the same shared EDI store", EXIT_OK, run(e).exitCode);
    }

    // ---------------------------------------------------------------------------------
    // Fail-closed semantics
    // ---------------------------------------------------------------------------------

    @Test
    public void should_exit0ButStillReport_when_failClosedIsFalse() throws Exception {
        assumeTrue(!isRoot());
        File dir = unwritableDir("fail-open");
        Map<String, String> e = env("hostPath", dir.getAbsolutePath());
        e.put("FAIL_CLOSED", "false");
        Result r = run(e);
        assertEquals("FAIL_CLOSED=false must not block the pod", EXIT_OK, r.exitCode);
        assertTrue("it must still print the diagnosis -- fail-open is not fail-silent:\n" + r,
                r.all().contains("STORAGE FAIL"));
    }

    @Test
    public void should_defaultToFailClosed_when_failClosedIsUnset() throws Exception {
        assumeTrue(!isRoot());
        File dir = unwritableDir("default-closed");
        Result r = run(env("hostPath", dir.getAbsolutePath()));
        assertEquals("the default must be fail-CLOSED", EXIT_CHECK_FAILED, r.exitCode);
    }

    // ---------------------------------------------------------------------------------
    // Usage errors are exit 2 and are NOT governed by FAIL_CLOSED
    // ---------------------------------------------------------------------------------

    @Test
    public void should_exit2_when_storageModeIsMissing() throws Exception {
        Map<String, String> e = new HashMap<>();
        e.put("CHECK_TYPE", "storage");
        e.put("PATHS", tmp.newFolder("m1").getAbsolutePath());
        assertEquals(EXIT_USAGE, run(e).exitCode);
    }

    @Test
    public void should_exit2_when_storageModeIsUnknown() throws Exception {
        Map<String, String> e = env("nfs", tmp.newFolder("m2").getAbsolutePath());
        Result r = run(e);
        assertEquals("an unknown mode must be a usage error, never a silent default",
                EXIT_USAGE, r.exitCode);
    }

    @Test
    public void should_exit2_when_pathsIsMissing() throws Exception {
        Map<String, String> e = new HashMap<>();
        e.put("CHECK_TYPE", "storage");
        e.put("STORAGE_MODE", "pvc");
        assertEquals(EXIT_USAGE, run(e).exitCode);
    }

    @Test
    public void should_exit2_when_pathIsRelative() throws Exception {
        assertEquals(EXIT_USAGE, run(env("hostPath", "relative/path")).exitCode);
    }

    @Test
    public void should_exit2_when_requireSubdirsEscapesTheStore() throws Exception {
        Map<String, String> e = env("hostPath", tmp.newFolder("escape").getAbsolutePath());
        e.put("REQUIRE_SUBDIRS", "../elsewhere");
        assertEquals(EXIT_USAGE, run(e).exitCode);
    }

    @Test
    public void should_stillExit2_when_usageErrorAndFailClosedIsFalse() throws Exception {
        Map<String, String> e = new HashMap<>();
        e.put("CHECK_TYPE", "storage");
        e.put("STORAGE_MODE", "pvc");
        e.put("FAIL_CLOSED", "false");
        assertEquals("FAIL_CLOSED governs CHECK results only -- a check that could not run "
                + "must never read as one that passed", EXIT_USAGE, run(e).exitCode);
    }

    // ---------------------------------------------------------------------------------
    // Mode-specific reporting
    // ---------------------------------------------------------------------------------

    @Test
    public void should_sayFsGroupIsInert_when_modeIsHostPath() throws Exception {
        Result r = run(env("hostPath", tmp.newFolder("note-hp").getAbsolutePath()));
        assertTrue(r.toString(), r.all().contains("fsGroup is INERT"));
    }

    @Test
    public void should_sayFsGroupApplies_when_modeIsEmptyDir() throws Exception {
        Result r = run(env("emptyDir", tmp.newFolder("note-ed").getAbsolutePath()));
        assertTrue("emptyDir is the OPPOSITE of hostPath here and must not repeat its note:\n" + r,
                r.all().contains("fsGroup DOES apply"));
        assertFalse(r.toString(), r.all().contains("fsGroup is INERT"));
    }

    /**
     * BCCE-6027 P2-T5 replaced the "deferred" note with a real check -- but the check needs
     * CLAIM_NAMES to know WHICH claim to ask about. Without it the expectation is still
     * unverifiable, and saying so remains the contract: an unrun check must never read as a
     * passing one.
     */
    @Test
    public void should_reportAccessModesAsUnverifiable_when_pvcAndNoClaimNames() throws Exception {
        Map<String, String> e = env("pvc", tmp.newFolder("note-pvc").getAbsolutePath());
        e.put("EXPECTED_ACCESS_MODE", "ReadWriteMany");
        Result r = run(e);
        assertEquals(EXIT_OK, r.exitCode);
        assertTrue("an unrunnable check must say so, not pass silently:\n" + r,
                r.all().contains("CLAIM_NAMES is not set"));
        assertTrue(r.toString(), r.all().contains("unverifiable without CLAIM_NAMES"));
    }

    /**
     * The degradation contract, and the single most important case in this file: on a cluster
     * that honours design D1.1b there is no ClusterRole, and off-cluster there is no service
     * account at all. Neither may fail the pod. A test JVM has no service-account volume, so
     * this exercises exactly the "cannot look" path.
     */
    @Test
    public void should_degradeAndStillPass_when_claimNamesSetButApiUnreachable() throws Exception {
        Map<String, String> e = env("pvc", tmp.newFolder("degrade").getAbsolutePath());
        e.put("EXPECTED_ACCESS_MODE", "ReadWriteMany");
        e.put("CLAIM_NAMES", "some-data-pvc");
        Result r = run(e);
        assertEquals("an unreachable API must not fail the pod:\n" + r, EXIT_OK, r.exitCode);
        assertTrue("it must say the check did not run:\n" + r,
                r.all().contains("NOT VERIFIED"));
        assertTrue("and name the reason:\n" + r,
                r.all().contains("no service account token mounted"));
    }

    /**
     * CLAIM_NAMES is POSITIONALLY aligned with PATHS. A length mismatch would silently compare
     * one store's expectations against another store's claim, so it is a usage error (exit 2,
     * ungoverned by FAIL_CLOSED) rather than a best-effort guess.
     */
    @Test
    public void should_exit2_when_claimNamesLengthDiffersFromPaths() throws Exception {
        Map<String, String> e = env("pvc", tmp.newFolder("misaligned").getAbsolutePath());
        e.put("CLAIM_NAMES", "one,two");
        Result r = run(e);
        assertEquals(EXIT_USAGE, r.exitCode);
        assertTrue(r.toString(), r.all().contains("positionally aligned"));
    }

    /**
     * The mount-source note needs no API and no privilege, and it is the only signal that
     * distinguishes "the volume mounted here" from "this is a directory on the container's own
     * ephemeral layer". A temp dir is the latter, so the note must say so rather than stay silent.
     */
    @Test
    public void should_reportMountSource_when_modeIsPvc() throws Exception {
        Map<String, String> e = env("pvc", tmp.newFolder("mountsrc").getAbsolutePath());
        Result r = run(e);
        assertEquals(EXIT_OK, r.exitCode);
        assertTrue("a non-mount store path must be called out:\n" + r,
                r.all().contains("is not itself a mount point"));
    }

    /** hostPath and emptyDir must not acquire any of the claim machinery. */
    @Test
    public void should_notRunClaimChecks_when_modeIsHostPath() throws Exception {
        Map<String, String> e = env("hostPath", tmp.newFolder("nohostclaims").getAbsolutePath());
        e.put("CLAIM_NAMES", "should-be-ignored");
        Result r = run(e);
        assertEquals(EXIT_OK, r.exitCode);
        assertFalse("claim checks are pvc-only:\n" + r, r.all().contains("NOT VERIFIED"));
        assertFalse(r.toString(), r.all().contains("should-be-ignored"));
    }

    @Test
    public void should_giveModeAppropriateRemediation_when_pvcCheckFails() throws Exception {
        assumeTrue(!isRoot());
        File dir = unwritableDir("pvc-fix");
        Result r = run(env("pvc", dir.getAbsolutePath()));
        assertEquals(EXIT_CHECK_FAILED, r.exitCode);
        assertTrue("pvc mode must not tell the operator to chown a node:\n" + r,
                r.all().contains("securityContext.fsGroup="));
        assertFalse(r.toString(), r.all().contains("on every node"));
    }

    // ---------------------------------------------------------------------------------
    // Dispatch
    // ---------------------------------------------------------------------------------

    @Test
    public void should_routeToStorageChecker_when_checkTypeIsStorage() throws Exception {
        Result r = run(env("hostPath", tmp.newFolder("dispatch").getAbsolutePath()));
        assertTrue("HelperUtility must announce the checker it routed to:\n" + r,
                r.all().contains("Storage Checker"));
    }

    @Test
    public void should_listStorageInUsage_when_noCheckTypeIsGiven() throws Exception {
        Result r = run(new HashMap<String, String>());
        assertEquals(EXIT_USAGE, r.exitCode);
        assertTrue("a check type absent from printUsage() is undiscoverable:\n" + r,
                r.all().contains("storage"));
    }

    // ---------------------------------------------------------------------------------
    // Harness
    // ---------------------------------------------------------------------------------

    private static Map<String, String> env(String mode, String paths) {
        Map<String, String> e = new HashMap<>();
        e.put("CHECK_TYPE", "storage");
        e.put("STORAGE_MODE", mode);
        e.put("PATHS", paths);
        // One attempt: these cases are deterministic, and the retry loop would otherwise add
        // its full budget to every failing test.
        e.put("TIMEOUT", "0");
        return e;
    }

    private File unwritableDir(String name) throws IOException {
        File dir = tmp.newFolder(name);
        Files.setPosixFilePermissions(dir.toPath(), PosixFilePermissions.fromString("r-xr-xr-x"));
        return dir;
    }

    private static boolean isRoot() {
        try {
            Object uid = Files.getAttribute(Paths.get("/proc/self"), "unix:uid");
            return uid instanceof Number && ((Number) uid).longValue() == 0L;
        } catch (Exception e) {
            return false;
        }
    }

    /** A real root:root 0755 directory from the host, or null if there is none to borrow. */
    private static Path firstRootOwned0755Dir() {
        for (String candidate : new String[] { "/srv", "/opt", "/usr/lib", "/mnt" }) {
            Path p = Paths.get(candidate);
            try {
                if (!Files.isDirectory(p)) {
                    continue;
                }
                long uid = ((Number) Files.getAttribute(p, "unix:uid")).longValue();
                long gid = ((Number) Files.getAttribute(p, "unix:gid")).longValue();
                long mode = ((Number) Files.getAttribute(p, "unix:mode")).longValue() & 07777;
                if (uid == 0 && gid == 0 && mode == 0755) {
                    return p;
                }
            } catch (Exception ignored) {
                // Not a candidate; try the next one.
            }
        }
        return null;
    }

    private static Result run(Map<String, String> environment) throws Exception {
        String cp = System.getProperty("bcce.test.classpath", System.getProperty("java.class.path"));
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
            throw new AssertionError("StorageChecker did not terminate within 60s");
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
