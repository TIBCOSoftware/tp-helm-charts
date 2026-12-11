package com.tibco.bcce.helper.checker;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AccessDeniedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.attribute.GroupPrincipal;
import java.nio.file.attribute.PosixFileAttributes;
import java.nio.file.attribute.UserPrincipal;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * Storage preflight checker for BCCE init containers.
 *
 * <p>WHAT THIS EXISTS TO CATCH. Every BCCE storage defect in the field has the same shape: the
 * directory is mounted, the pod starts, and the first write fails somewhere deep inside the
 * application with a stack trace that names neither the uid nor the directory's owner. In
 * hostPath mode a {@code DirectoryOrCreate} volume is created by the kubelet as
 * {@code root:root 0755} while every BCCE service runs 1100:2000, so the mount is present and
 * unusable. {@code fsGroup} does NOT fix that -- the kubelet only applies fsGroup ownership to
 * volume types it manages, and a hostPath is not one of them.
 *
 * <p>This checker REPORTS and then FAILS. It deliberately does not repair the mount: the
 * container it replaces ({@code init-edi-dirs}) CrashLooped on a bare {@code mkdir}, which
 * conflated diagnosis with fix and told the operator nothing. The one-line diagnosis below --
 * effective identity, the directory's real owner and mode, and the exact command that fixes
 * it -- is as much the deliverable as the exit code.
 *
 * <p>WRITABILITY IS PROVED, NOT ASKED. {@link java.io.File#canWrite()} is never used: it
 * consults the access(2)-style permission bits for the file owner/group and lies under
 * supplemental groups and under ACLs. The check creates a probe file, writes to it, and then
 * STATS THE PROBE BACK -- if the file it just created is owned by a different uid, the backing
 * store is squashing identity (NFS {@code root_squash} / {@code all_squash} and several CSI
 * drivers do this) and a later write by the application will fail even though this one
 * appeared to succeed.
 *
 * <p>Environment Variables:
 * <ul>
 *   <li>STORAGE_MODE (required): hostPath | pvc | emptyDir -- selects the mode-specific notes
 *       and the remediation advice. Unknown values are a usage error, never a silent default.</li>
 *   <li>PATHS (required): comma-separated absolute paths to check. Each is a STORE ROOT.</li>
 *   <li>REQUIRE_SUBDIRS (optional): comma-separated subdirectory names required under EVERY
 *       path in PATHS. Empty means none.</li>
 *   <li>CREATE_MISSING (optional, default false): create missing REQUIRE_SUBDIRS entries.
 *       Never applies to a PATHS root -- see below.</li>
 *   <li>EXPECTED_ACCESS_MODE (optional, pvc only): comma-separated access modes the bound
 *       claim must grant. Since BCCE-6027 P2-T5 this is COMPARED against what the claim
 *       actually grants, not merely echoed -- but only when CLAIM_NAMES is also set and the
 *       API is readable; otherwise it is reported as declared-but-unverified.</li>
 *   <li>CLAIM_NAMES (optional, pvc only): comma-separated PersistentVolumeClaim names,
 *       POSITIONALLY ALIGNED WITH PATHS. Enables the claim-level checks below. Absent means
 *       the filesystem checks run alone, which is the pre-P2-T5 behaviour.</li>
 *   <li>FAIL_CLOSED (optional, default true): when false, a failed check is reported and the
 *       container exits 0 instead of blocking the pod.</li>
 *   <li>RETRY_INTERVAL (optional, default 5): seconds between attempts.</li>
 *   <li>TIMEOUT (optional, default 60): total seconds before giving up.</li>
 *   <li>RESULT_FILE (optional): file path to write the result (OK/FAIL) to.</li>
 * </ul>
 *
 * <p>A PATHS ROOT IS NEVER CREATED, in any mode, whatever CREATE_MISSING says. A missing store
 * root means the volume did not mount; creating it inside the container would produce a
 * writable directory on the container's own ephemeral filesystem and turn a hard, visible
 * mount failure into silent data loss. Only REQUIRE_SUBDIRS entries are ever created.
 *
 * <p>CLAIM-LEVEL CHECKS (pvc mode, BCCE-6027 P2-T5) READ THE NAMESPACED PVC AND NOTHING ELSE.
 * Two things about the claim behind a store are worth knowing and neither is visible on the
 * filesystem: whether the claim is Bound, and which access modes it actually GRANTS as opposed
 * to which were requested. Both live on the namespaced PVC and need only the {@code get} on
 * {@code persistentvolumeclaims} that the chart's Role already ships.
 *
 * <p>TWO FURTHER CHECKS WERE REMOVED IN BCCE-6027 S4 AND SHOULD NOT BE REINSTATED CASUALLY.
 * Whether the claim is backed by a {@code local} PersistentVolume, and whether that PV's
 * StorageClass binds with {@code WaitForFirstConsumer}, were both implemented and both
 * unreachable: {@code PersistentVolume} and {@code StorageClass} are CLUSTER-SCOPED, and design
 * D1.1b makes it an invariant that this chart creates no ClusterRole, having rejected a whole
 * storage mode to keep it. The reads therefore returned 403 on every conforming cluster, and the
 * only thing they produced in practice was a five-line "not verified" NOTE printed by every
 * pvc-mode preflight -- four per install -- on every pod start. Measured across BCCE-6027 S3 and
 * S4: never once verified, on RWO, on RWX, and on the adopted-claim failure path. Deleted rather
 * than left to advertise a check that never ran. Reinstating them requires a decision about
 * cluster-scoped RBAC first, not a code change first.
 *
 * <p>WHAT THE ACCESS-MODE COMPARISON DOES AND DOES NOT PROVE. It compares the modes the bound
 * volume CLAIMS to grant against the modes the chart asked for. It cannot prove the backing
 * storage really honours them: a provisioner is free to echo back {@code ReadWriteMany} on a
 * volume that will not survive two writers, and several do. This is the same epistemic limit
 * the render-time guard G-A states for StorageClass names -- naming a class does not prove it
 * is RWX, and a claim reporting RWX does not prove it either. What it DOES catch is the honest
 * provisioner that downgrades the request, which is the common case and is otherwise silent
 * until the second pod fails to attach.
 *
 * <p>Exit codes:
 * <ul>
 *   <li>0: all checks passed (or a check failed with FAIL_CLOSED=false)</li>
 *   <li>1: a check failed and FAIL_CLOSED is true</li>
 *   <li>2: usage error -- a missing or unparseable environment variable. This is a CHART
 *       defect, not an environment problem, so it is NOT governed by FAIL_CLOSED: an
 *       unrunnable check must never read as a passing one.</li>
 * </ul>
 *
 * @author TIBCO BCCE Team
 * @version 1.8.0
 */
public class StorageChecker {

    private static final int DEFAULT_TIMEOUT_SECONDS = 60;
    private static final int DEFAULT_RETRY_INTERVAL_SECONDS = 5;

    static final String MODE_HOST_PATH = "hostpath";
    static final String MODE_PVC = "pvc";
    static final String MODE_EMPTY_DIR = "emptydir";

    public static void main(String[] args) {
        String resultFile = System.getenv("RESULT_FILE");
        try {
            String modeRaw = trimmed(System.getenv("STORAGE_MODE"));
            String pathsRaw = trimmed(System.getenv("PATHS"));

            if (modeRaw.isEmpty()) {
                usage("STORAGE_MODE environment variable is required (hostPath|pvc|emptyDir)");
                return;
            }
            String mode = modeRaw.toLowerCase(Locale.ROOT);
            if (!MODE_HOST_PATH.equals(mode) && !MODE_PVC.equals(mode) && !MODE_EMPTY_DIR.equals(mode)) {
                usage("Invalid STORAGE_MODE '" + modeRaw + "' -- expected one of hostPath, pvc, emptyDir");
                return;
            }
            if (pathsRaw.isEmpty()) {
                usage("PATHS environment variable is required (comma-separated absolute paths)");
                return;
            }

            List<String> paths = splitList(pathsRaw);
            if (paths.isEmpty()) {
                usage("PATHS contained no usable entries: '" + pathsRaw + "'");
                return;
            }
            for (String p : paths) {
                if (!p.startsWith("/")) {
                    usage("PATHS entry '" + p + "' is not an absolute path");
                    return;
                }
            }

            List<String> subdirs = splitList(System.getenv("REQUIRE_SUBDIRS"));
            for (String s : subdirs) {
                if (s.startsWith("/") || s.contains("..")) {
                    usage("REQUIRE_SUBDIRS entry '" + s + "' must be a plain relative name");
                    return;
                }
            }
            List<String> expectedAccessModes = splitList(System.getenv("EXPECTED_ACCESS_MODE"));
            List<String> claimNames = splitList(System.getenv("CLAIM_NAMES"));
            if (!claimNames.isEmpty() && claimNames.size() != paths.size()) {
                // Positional alignment is the contract; a mismatch would silently check the
                // wrong claim against the wrong store, which is worse than not checking.
                usage("CLAIM_NAMES has " + claimNames.size() + " entr"
                        + (claimNames.size() == 1 ? "y" : "ies") + " but PATHS has " + paths.size()
                        + " -- they are positionally aligned and must be the same length");
                return;
            }

            boolean createMissing = parseBoolean("CREATE_MISSING", false);
            boolean failClosed = parseBoolean("FAIL_CLOSED", true);
            int retryInterval = parseInt("RETRY_INTERVAL", DEFAULT_RETRY_INTERVAL_SECONDS);
            int timeout = parseInt("TIMEOUT", DEFAULT_TIMEOUT_SECONDS);

            Identity self = Identity.current();

            printHeader();
            System.out.println("Storage mode:  " + modeRaw);
            System.out.println("Paths:         " + String.join(", ", paths));
            System.out.println("Require dirs:  " + (subdirs.isEmpty() ? "(none)" : String.join(", ", subdirs)));
            System.out.println("Create missing:" + createMissing);
            System.out.println("Fail closed:   " + failClosed);
            System.out.println("Identity:      " + self);
            if (!expectedAccessModes.isEmpty()) {
                System.out.println("Expected access modes: " + String.join(", ", expectedAccessModes));
            }
            if (!trimmed(resultFile).isEmpty()) {
                System.out.println("Result file:   " + resultFile);
            }
            printModeNotes(mode, self, expectedAccessModes, claimNames);
            System.out.println("========================================");
            System.out.println();

            List<String> failures = checkWithRetry(mode, paths, subdirs, createMissing, self,
                    retryInterval, timeout);

            // Claim-level checks run ONCE, outside the retry loop. Retrying them would re-ask a
            // question whose answer cannot change while this pod runs -- the volume is already
            // mounted, so its claim is already bound -- and would hammer the API server once per
            // interval for the whole timeout on a cluster that is simply refusing the read.
            if (MODE_PVC.equals(mode)) {
                failures.addAll(checkClaims(paths, claimNames, expectedAccessModes));
            }

            if (failures.isEmpty()) {
                System.out.println("STORAGE OK " + String.join(", ", paths)
                        + ": writable by uid=" + self.uid + " gid=" + self.gid
                        + (subdirs.isEmpty() ? "" : "; required subdirectories present"));
                writeResult(resultFile, "OK");
                System.exit(0);
                return;
            }

            for (String f : failures) {
                System.err.println(f);
            }
            writeResult(resultFile, "FAIL");
            if (failClosed) {
                System.err.println("Storage preflight FAILED and FAIL_CLOSED=true -- blocking pod startup.");
                System.exit(1);
            } else {
                System.err.println("Storage preflight FAILED but FAIL_CLOSED=false -- continuing anyway. "
                        + "The application will hit these same errors at runtime.");
                System.exit(0);
            }

        } catch (Exception e) {
            System.err.println("ERROR: Unexpected error in storage checker");
            System.err.println("Error message: " + e.getMessage());
            e.printStackTrace();
            writeResult(resultFile, "FAIL");
            System.exit(1);
        }
    }

    // ------------------------------------------------------------------------------------
    // Check loop
    // ------------------------------------------------------------------------------------

    /**
     * Retries because a volume can still be settling (a CSI attach in flight, a slow NFS
     * mount). The diagnosis is printed on EVERY attempt rather than only at the end: a
     * permission defect is deterministic and the operator should see the fix line in the log
     * immediately, not after the timeout expires.
     */
    private static List<String> checkWithRetry(String mode, List<String> paths, List<String> subdirs,
                                               boolean createMissing, Identity self,
                                               int retryIntervalSeconds, int timeoutSeconds) {
        Instant start = Instant.now();
        List<String> failures;
        while (true) {
            long elapsed = Duration.between(start, Instant.now()).getSeconds();
            System.out.println("Checking storage (attempt at " + elapsed + "s)...");
            failures = new ArrayList<>();
            for (String p : paths) {
                failures.addAll(checkStore(mode, Paths.get(p), subdirs, createMissing, self));
            }
            if (failures.isEmpty()) {
                return failures;
            }
            for (String f : failures) {
                System.out.println(f);
            }
            if (elapsed >= timeoutSeconds) {
                System.err.println("ERROR: Storage preflight still failing after " + timeoutSeconds + " seconds");
                return failures;
            }
            System.out.println("Retrying in " + retryIntervalSeconds + "s...");
            try {
                Thread.sleep(retryIntervalSeconds * 1000L);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                System.err.println("Interrupted while waiting for retry");
                return failures;
            }
        }
    }

    /** One store root plus its required subdirectories. */
    private static List<String> checkStore(String mode, Path root, List<String> subdirs,
                                           boolean createMissing, Identity self) {
        List<String> failures = new ArrayList<>();

        if (!Files.exists(root, LinkOption.NOFOLLOW_LINKS)) {
            // Never created here -- a missing store root means the volume did not mount.
            failures.add(failWithFix(mode, root, "does not exist (the volume did not mount; a store "
                    + "root is never created by this check, because creating it would put the data on "
                    + "the container's own ephemeral filesystem)", self, nearestExisting(root),
                    "check that the volume and volumeMount for this path are present in the pod spec "
                            + "and that the backing " + (MODE_HOST_PATH.equals(mode)
                                ? "node directory exists" : "claim is bound") + "."));
            return failures;
        }
        if (!Files.isDirectory(root)) {
            failures.add(fail(mode, root, "exists but is not a directory", self, root));
            return failures;
        }
        String writeFailure = probeWritable(mode, root, self);
        if (writeFailure != null) {
            failures.add(writeFailure);
            // Subdirectory checks below would all fail for the same reason; one diagnosis is
            // the useful output, not seven copies of it.
            return failures;
        }

        for (String name : subdirs) {
            Path sub = root.resolve(name);
            if (!Files.exists(sub, LinkOption.NOFOLLOW_LINKS)) {
                if (!createMissing) {
                    failures.add(fail(mode, sub, "required subdirectory is missing and "
                            + "CREATE_MISSING=false", self, root));
                    continue;
                }
                try {
                    Files.createDirectories(sub);
                    System.out.println("  created missing subdirectory " + sub);
                } catch (IOException e) {
                    failures.add(fail(mode, sub, "required subdirectory is missing and could not be "
                            + "created (" + e.getClass().getSimpleName() + ": " + e.getMessage() + ")",
                            self, root));
                    continue;
                }
            } else if (!Files.isDirectory(sub)) {
                failures.add(fail(mode, sub, "required subdirectory exists but is not a directory",
                        self, sub));
                continue;
            }
            String subFailure = probeWritable(mode, sub, self);
            if (subFailure != null) {
                failures.add(subFailure);
            }
        }
        return failures;
    }

    /**
     * Proves writability by doing it. Returns null on success, or the one-line diagnosis.
     *
     * <p>The second half -- statting the probe back -- is what catches uid squashing. A store
     * that maps every write to some other uid accepts the create and then hands the
     * application files it does not own, so "the create succeeded" is not evidence on its own.
     */
    private static String probeWritable(String mode, Path dir, Identity self) {
        Path probe = null;
        try {
            probe = Files.createTempFile(dir, ".bcce-storage-preflight-", ".probe");
            Files.write(probe, "bcce-storage-preflight".getBytes(StandardCharsets.UTF_8));
            long probeUid = numericAttr(probe, "unix:uid");
            long probeGid = numericAttr(probe, "unix:gid");
            if (self.uid >= 0 && probeUid >= 0 && probeUid != self.uid) {
                return failWithFix(mode, dir,
                        "wrote a probe file but the backing store SQUASHED its ownership to uid="
                                + probeUid + " gid=" + probeGid + " (expected uid=" + self.uid
                                + ") -- writes appear to succeed and the application does not own what it wrote",
                        self, dir,
                        "the store is remapping identity (NFS root_squash/all_squash or a CSI driver "
                                + "with a fixed uid). Export it with no_root_squash and matching id ranges, "
                                + "or use a StorageClass that preserves uid.");
            }
            return null;
        } catch (AccessDeniedException e) {
            return fail(mode, dir, "not writable", self, dir);
        } catch (IOException e) {
            return fail(mode, dir, "not writable (" + e.getClass().getSimpleName() + ": "
                    + e.getMessage() + ")", self, dir);
        } finally {
            if (probe != null) {
                try {
                    Files.deleteIfExists(probe);
                } catch (IOException ignored) {
                    // A probe we could create but not delete is not itself a storage defect
                    // worth blocking a pod over; the write test already answered the question.
                }
            }
        }
    }

    // ------------------------------------------------------------------------------------
    // The diagnosis line
    // ------------------------------------------------------------------------------------

    private static String fail(String mode, Path subject, String reason, Identity self, Path statTarget) {
        return failWithFix(mode, subject, reason, self, statTarget, defaultFix(mode, self));
    }

    /**
     * THE failure line. One line, because it has to survive being read in
     * {@code kubectl logs} by someone who did not write the chart: what failed, who we are,
     * who owns the directory, and the command that fixes it.
     */
    private static String failWithFix(String mode, Path subject, String reason, Identity self,
                                      Path statTarget, String fix) {
        DirStat stat = DirStat.of(statTarget);
        StringBuilder sb = new StringBuilder();
        sb.append("STORAGE FAIL ").append(subject).append(": ").append(reason).append(". ");
        sb.append("effective uid=").append(self.uid)
          .append(" gid=").append(self.gid)
          .append(" groups=").append(self.groupsBracketed()).append("; ");
        sb.append(statTarget.equals(subject) ? "dir " : "nearest existing " + statTarget + " ");
        sb.append("owner=").append(stat.uid).append(":").append(stat.gid)
          .append(" (").append(stat.userName).append(":").append(stat.groupName).append(")")
          .append(" mode=").append(stat.mode).append(". ");
        sb.append("Fix: ").append(fix);
        return sb.toString();
    }

    private static String defaultFix(String mode, Identity self) {
        if (MODE_HOST_PATH.equals(mode)) {
            // Deliberately the literal <hostPath> and not the container path: on a hostPath
            // volume the directory to chown lives on the NODE, and the container path is only
            // guaranteed to equal it for this chart's own fixed mounts.
            return "chown " + self.uid + ":" + self.gid + " && chmod 2775 <hostPath> on every node, "
                    + "or use storage.mode=pvc.";
        }
        if (MODE_PVC.equals(mode)) {
            return "the provisioned volume is not writable by this uid -- set pod "
                    + "securityContext.fsGroup=" + self.gid + ", or use a StorageClass whose "
                    + "provisioner honours fsGroup (several NFS and CSI drivers do not), "
                    + "or pre-chown the share to " + self.uid + ":" + self.gid + ".";
        }
        return "an emptyDir is chart-owned and should always be writable -- check that pod "
                + "securityContext.fsGroup=" + self.gid + " is set and that the volumeMount is "
                + "not readOnly.";
    }

    private static void printModeNotes(String mode, Identity self, List<String> expectedAccessModes,
                                       List<String> claimNames) {
        if (MODE_HOST_PATH.equals(mode)) {
            System.out.println("NOTE: hostPath mode -- securityContext.fsGroup is INERT here. The kubelet "
                    + "applies fsGroup ownership only to volume types it manages, and hostPath is not one "
                    + "of them, so the directory keeps whatever owner and mode the node gives it "
                    + "(DirectoryOrCreate creates it root:root 0755). Group-writability must be arranged "
                    + "on the node.");
        } else if (MODE_PVC.equals(mode)) {
            System.out.println("NOTE: pvc mode -- fsGroup applies for provisioners that honour it.");
            if (claimNames.isEmpty()) {
                System.out.println("NOTE: CLAIM_NAMES is not set, so the claim-level checks "
                        + "(Bound, granted accessModes) do not run. Only the filesystem checks "
                        + "below apply."
                        + (expectedAccessModes.isEmpty() ? ""
                            : " Declared expectation, unverifiable without CLAIM_NAMES: "
                              + String.join(",", expectedAccessModes) + "."));
            } else {
                System.out.println("NOTE: claims: " + String.join(", ", claimNames)
                        + (expectedAccessModes.isEmpty() ? ""
                            : "; expected accessModes: " + String.join(",", expectedAccessModes)));
            }
        } else {
            System.out.println("NOTE: emptyDir mode -- fsGroup DOES apply (the kubelet manages this volume), "
                    + "so a failure here is a pod-spec defect rather than a node or storage-class one.");
        }
    }

    // ------------------------------------------------------------------------------------
    // Claim-level checks (pvc mode, BCCE-6027 P2-T5)
    // ------------------------------------------------------------------------------------

    /**
     * The claim behind each store: that it is Bound, and that its granted accessModes cover what
     * the chart asked for. Namespaced reads only -- see the class javadoc for the two
     * cluster-scoped checks removed in S4.
     *
     * <p>Returns only HARD failures. Everything that could not be established prints a NOTE and
     * returns nothing, because "the chart is not allowed to look" and "the chart looked and
     * found a defect" must not produce the same exit code.
     */
    private static List<String> checkClaims(List<String> paths, List<String> claimNames,
                                            List<String> expectedAccessModes) {
        List<String> failures = new ArrayList<>();
        for (int i = 0; i < paths.size(); i++) {
            String path = paths.get(i);
            // The mount source is free, needs no API and no privilege, and answers the question
            // the claim checks are a proxy for: did this path actually get a volume, or are we
            // about to write to the container's own ephemeral layer?
            String source = mountSourceOf(path);
            if (source == null) {
                System.out.println("NOTE: " + path + " is not itself a mount point (per "
                        + "/proc/self/mountinfo) -- it is a directory on the container filesystem. "
                        + "In pvc mode that usually means the volume mounted at an ancestor path, "
                        + "which is fine, or did not mount at all, which is not. The write probe "
                        + "above cannot tell those apart; `kubectl describe pod` can.");
            } else {
                System.out.println("NOTE: " + path + " is mounted from " + source + ".");
            }
        }

        if (claimNames.isEmpty()) {
            return failures;
        }
        KubeApi api = KubeApi.available();
        if (api == null) {
            // The reason is worked out, not assumed. A token that is mounted but
            // unreadable (fsGroup / volume mode mismatch) is a fault, and must not be reported as
            // "no token mounted". The no-token wording is unchanged.
            System.out.println("NOTE: claim-level checks NOT VERIFIED -- " + KubeApi.unavailableReason()
                    + ", so the Kubernetes API cannot be reached. The filesystem checks above "
                    + "still apply.");
            return failures;
        }

        for (int i = 0; i < claimNames.size(); i++) {
            String claim = claimNames.get(i);
            String path = i < paths.size() ? paths.get(i) : claim;
            KubeApi.Result pvc = api.getPvc(claim);
            if (!pvc.verified) {
                System.out.println("NOTE: claim " + claim + " NOT VERIFIED -- " + pvc.reason);
                continue;
            }
            String phase = Json.string(pvc.body, "status", "phase");
            if (phase != null && !"Bound".equals(phase)) {
                // Not a failure: a pod whose volume mounted is running against a bound claim by
                // definition, so an unbound phase here means we are reading a different object
                // or racing a rebind -- neither is evidence of a storage defect.
                System.out.println("NOTE: claim " + claim + " reports phase=" + phase
                        + ", not Bound, although its volume is mounted -- treat as informational.");
            }

            List<String> granted = Json.stringArray(pvc.body, "status", "accessModes");
            if (granted.isEmpty()) {
                System.out.println("NOTE: claim " + claim + " reports no granted accessModes yet.");
            } else if (!expectedAccessModes.isEmpty()) {
                List<String> missing = new ArrayList<>();
                for (String want : expectedAccessModes) {
                    if (!containsIgnoreCase(granted, want)) {
                        missing.add(want);
                    }
                }
                if (missing.isEmpty()) {
                    System.out.println("NOTE: claim " + claim + " grants " + granted
                            + " which covers the expected " + expectedAccessModes + ".");
                } else {
                    failures.add("STORAGE FAIL " + path + ": the bound claim " + claim + " grants "
                            + granted + " but this store needs " + expectedAccessModes + " -- missing "
                            + missing + ". The volume is usable by ONE pod at a time; the cross-pod "
                            + "handoff this store exists for will fail the moment a second pod is "
                            + "scheduled elsewhere, and a rolling update will deadlock on "
                            + "Multi-Attach. Fix: bind this claim to a StorageClass that really "
                            + "grants " + missing + ", or point both services at a pre-provisioned "
                            + "share with global.storage.<store>.existingClaimName. Note this "
                            + "compares what the volume CLAIMS to grant, not what the backend can "
                            + "actually do.");
                }
            }

        }
        return failures;
    }

    private static boolean containsIgnoreCase(List<String> haystack, String needle) {
        for (String h : haystack) {
            if (h != null && h.equalsIgnoreCase(needle)) {
                return true;
            }
        }
        return false;
    }

    /**
     * The {@code fstype source} this path is mounted from, or null when it is not itself a mount
     * point. Read from {@code /proc/self/mountinfo}, whose field layout is
     * {@code id parent major:minor root mountPoint options... - fstype source superOptions} --
     * the separator is a lone {@code -}, and the optional fields before it are why the fstype
     * cannot be addressed by a fixed index.
     */
    static String mountSourceOf(String path) {
        Path info = Paths.get("/proc/self/mountinfo");
        if (!Files.isReadable(info)) {
            return null;
        }
        try {
            String match = null;
            for (String line : Files.readAllLines(info, StandardCharsets.UTF_8)) {
                String[] f = line.split(" ");
                if (f.length < 7 || !path.equals(unescapeMountField(f[4]))) {
                    continue;
                }
                int sep = -1;
                for (int i = 6; i < f.length; i++) {
                    if ("-".equals(f[i])) {
                        sep = i;
                        break;
                    }
                }
                if (sep < 0 || sep + 2 >= f.length) {
                    continue;
                }
                // Later lines win: a path mounted twice shows the mount that is actually visible.
                match = f[sep + 1] + " " + unescapeMountField(f[sep + 2]);
            }
            return match;
        } catch (IOException e) {
            return null;
        }
    }

    /** mountinfo octal-escapes space, tab, newline and backslash in path fields. */
    private static String unescapeMountField(String s) {
        if (s == null || s.indexOf('\\') < 0) {
            return s;
        }
        StringBuilder sb = new StringBuilder(s.length());
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\\' && i + 3 < s.length()) {
                try {
                    sb.append((char) Integer.parseInt(s.substring(i + 1, i + 4), 8));
                    i += 3;
                    continue;
                } catch (NumberFormatException ignored) {
                    // fall through and keep the backslash literally
                }
            }
            sb.append(c);
        }
        return sb.toString();
    }

    // ------------------------------------------------------------------------------------
    // Identity and stat
    // ------------------------------------------------------------------------------------

    /**
     * The effective identity of this process. Read from {@code /proc/self/status} rather than
     * shelled out to {@code id}: no subprocess, no dependency on coreutils being in the image,
     * and it reports the SUPPLEMENTAL groups, which no pure-Java API exposes. Falls back to
     * {@code id} and then to whatever a probe file reveals.
     */
    static final class Identity {
        final long uid;
        final long gid;
        final List<Long> groups;
        final String source;

        Identity(long uid, long gid, List<Long> groups, String source) {
            this.uid = uid;
            this.gid = gid;
            this.groups = groups;
            this.source = source;
        }

        static Identity current() {
            Identity fromProc = fromProcStatus();
            if (fromProc != null) {
                return fromProc;
            }
            Identity fromId = fromIdCommand();
            if (fromId != null) {
                return fromId;
            }
            return new Identity(-1, -1, new ArrayList<>(), "unavailable");
        }

        private static Identity fromProcStatus() {
            Path status = Paths.get("/proc/self/status");
            if (!Files.isReadable(status)) {
                return null;
            }
            try {
                long uid = -1;
                long gid = -1;
                List<Long> groups = new ArrayList<>();
                for (String line : Files.readAllLines(status, StandardCharsets.UTF_8)) {
                    // "Uid:\treal\teffective\tsaved\tfs" -- the EFFECTIVE uid is field 2.
                    if (line.startsWith("Uid:")) {
                        String[] f = line.substring(4).trim().split("\\s+");
                        if (f.length >= 2) {
                            uid = Long.parseLong(f[1]);
                        }
                    } else if (line.startsWith("Gid:")) {
                        String[] f = line.substring(4).trim().split("\\s+");
                        if (f.length >= 2) {
                            gid = Long.parseLong(f[1]);
                        }
                    } else if (line.startsWith("Groups:")) {
                        String rest = line.substring(7).trim();
                        if (!rest.isEmpty()) {
                            for (String g : rest.split("\\s+")) {
                                groups.add(Long.parseLong(g));
                            }
                        }
                    }
                }
                if (uid < 0 || gid < 0) {
                    return null;
                }
                return new Identity(uid, gid, groups, "/proc/self/status");
            } catch (IOException | NumberFormatException e) {
                return null;
            }
        }

        private static Identity fromIdCommand() {
            try {
                Process p = new ProcessBuilder("sh", "-c", "id -u; id -g; id -G")
                        .redirectErrorStream(true).start();
                String out;
                try (java.io.InputStream in = p.getInputStream()) {
                    out = new String(readAll(in), StandardCharsets.UTF_8);
                }
                p.waitFor();
                String[] lines = out.trim().split("\\R");
                if (lines.length < 2) {
                    return null;
                }
                long uid = Long.parseLong(lines[0].trim());
                long gid = Long.parseLong(lines[1].trim());
                List<Long> groups = new ArrayList<>();
                if (lines.length >= 3) {
                    for (String g : lines[2].trim().split("\\s+")) {
                        groups.add(Long.parseLong(g));
                    }
                }
                return new Identity(uid, gid, groups, "id(1)");
            } catch (Exception e) {
                return null;
            }
        }

        private static byte[] readAll(java.io.InputStream in) throws IOException {
            java.io.ByteArrayOutputStream bos = new java.io.ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) {
                bos.write(buf, 0, n);
            }
            return bos.toByteArray();
        }

        String groupsBracketed() {
            Set<String> rendered = new LinkedHashSet<>();
            for (Long g : groups) {
                rendered.add(String.valueOf(g));
            }
            return "[" + String.join(",", rendered) + "]";
        }

        @Override
        public String toString() {
            return "uid=" + uid + " gid=" + gid + " groups=" + groupsBracketed() + " (from " + source + ")";
        }
    }

    /** Owner, group and permission bits of a directory, degraded rather than thrown. */
    static final class DirStat {
        final String uid;
        final String gid;
        final String userName;
        final String groupName;
        final String mode;

        private DirStat(String uid, String gid, String userName, String groupName, String mode) {
            this.uid = uid;
            this.gid = gid;
            this.userName = userName;
            this.groupName = groupName;
            this.mode = mode;
        }

        static DirStat of(Path p) {
            String uid = "?";
            String gid = "?";
            String userName = "?";
            String groupName = "?";
            String mode = "?";
            long u = numericAttr(p, "unix:uid");
            long g = numericAttr(p, "unix:gid");
            if (u >= 0) {
                uid = String.valueOf(u);
            }
            if (g >= 0) {
                gid = String.valueOf(g);
            }
            long m = numericAttr(p, "unix:mode");
            if (m >= 0) {
                // Mask off the file-type bits; 4 octal digits so setgid (02775) is visible.
                mode = String.format("0%o", m & 07777);
            }
            try {
                PosixFileAttributes attrs = Files.readAttributes(p, PosixFileAttributes.class);
                UserPrincipal owner = attrs.owner();
                GroupPrincipal group = attrs.group();
                if (owner != null) {
                    userName = owner.getName();
                }
                if (group != null) {
                    groupName = group.getName();
                }
            } catch (IOException | UnsupportedOperationException e) {
                // A uid with no /etc/passwd entry is normal in a hardened image; the numbers
                // above are the part that matters and they are already resolved.
                userName = uid;
                groupName = gid;
            }
            return new DirStat(uid, gid, userName, groupName, mode);
        }
    }

    private static long numericAttr(Path p, String attr) {
        try {
            Object v = Files.getAttribute(p, attr);
            if (v instanceof Number) {
                return ((Number) v).longValue();
            }
            return -1;
        } catch (IOException | UnsupportedOperationException | IllegalArgumentException e) {
            return -1;
        }
    }

    /** Deepest existing ancestor, so a missing path still yields a useful owner/mode. */
    private static Path nearestExisting(Path p) {
        Path cur = p.getParent();
        while (cur != null && !Files.exists(cur)) {
            cur = cur.getParent();
        }
        return cur == null ? Paths.get("/") : cur;
    }

    // ------------------------------------------------------------------------------------
    // Env parsing
    // ------------------------------------------------------------------------------------

    private static String trimmed(String s) {
        return s == null ? "" : s.trim();
    }

    private static List<String> splitList(String raw) {
        List<String> out = new ArrayList<>();
        if (raw == null) {
            return out;
        }
        for (String part : raw.split(",")) {
            String t = part.trim();
            if (!t.isEmpty()) {
                out.add(t);
            }
        }
        return out;
    }

    private static boolean parseBoolean(String name, boolean dflt) {
        String v = trimmed(System.getenv(name));
        if (v.isEmpty()) {
            return dflt;
        }
        return "true".equalsIgnoreCase(v) || "yes".equalsIgnoreCase(v) || "1".equals(v);
    }

    private static int parseInt(String name, int dflt) {
        String v = trimmed(System.getenv(name));
        if (v.isEmpty()) {
            return dflt;
        }
        try {
            return Integer.parseInt(v);
        } catch (NumberFormatException e) {
            System.err.println("WARNING: Invalid " + name + " '" + v + "', using default: " + dflt);
            return dflt;
        }
    }

    /**
     * Exit 2 and say why. A usage error is a chart defect: FAIL_CLOSED deliberately does not
     * relax it, because a check that could not run must never be mistaken for one that passed.
     */
    private static void usage(String message) {
        System.err.println("ERROR: " + message);
        System.err.println();
        System.err.println("StorageChecker environment:");
        System.err.println("  STORAGE_MODE          hostPath | pvc | emptyDir   (required)");
        System.err.println("  PATHS                 comma-separated absolute store roots (required)");
        System.err.println("  REQUIRE_SUBDIRS       comma-separated subdirectory names (optional)");
        System.err.println("  CREATE_MISSING        true|false, default false (optional)");
        System.err.println("  EXPECTED_ACCESS_MODE  comma-separated, pvc only (optional)");
        System.err.println("  CLAIM_NAMES           comma-separated PVC names aligned with PATHS,");
        System.err.println("                        pvc only (optional)");
        System.err.println("  FAIL_CLOSED           true|false, default true (optional)");
        System.err.println("  RETRY_INTERVAL        seconds, default 5 (optional)");
        System.err.println("  TIMEOUT               seconds, default 60 (optional)");
        System.err.println("  RESULT_FILE           path to write OK/FAIL (optional)");
        System.exit(2);
    }

    private static void writeResult(String resultFile, String result) {
        if (resultFile == null || resultFile.trim().isEmpty()) {
            return;
        }
        try {
            Files.write(Paths.get(resultFile), result.getBytes(StandardCharsets.UTF_8));
            System.out.println("Result written to: " + resultFile);
        } catch (IOException e) {
            System.err.println("WARNING: Could not write result file: " + e.getMessage());
        }
    }

    private static void printHeader() {
        System.out.println("========================================");
        System.out.println("BCCE Helper Utility v1.8.0 - Storage Checker");
        System.out.println("========================================");
    }
}
