#!/bin/sh
# The helper image no longer carries a JDBC driver. This wrapper assembles
# the driver classpath at start-up and launches the utility with -cp.
#
# WHY A WRAPPER AND NOT A LONGER -cp. Java's classpath wildcard is NOT a shell glob and does
# NOT recurse: only a TRAILING /* works, and a/*/b/* resolves to nothing. MEASURED in this
# image, 2026-10-11, with a positive control:
#     -cp /tmp/a/jars/*  -> runs        -cp /tmp/a/*/*  -> ClassNotFoundException
#
# WHY IT EXTRACTS. The supplement mount does NOT contain jars in imageVolume or initContainer
# mode. It contains TIB_bcce-supplements_<v>.tar.gz + supplements.json, exactly as the
# supplements IMAGE ships them (Dockerfile.bcce-supplements). `jars/` appears only after
# `tar xzf --strip-components=1`, which the SERVICE does in its own writable staging dir
# (bcce-artifacts-lib.sh _ingest_supplements) -- a place no init container can reach.
# We mirror that extraction here, step for step and WITHOUT narrowing it, because a probe that
# unpacks the bundle differently from the app is exactly the version-skew false positive that
# loading the SAME driver the application loads is meant to prevent.
#
# SCRATCH IS OVERRIDABLE ON PURPOSE. BCCE_DRIVER_SCRATCH exists so that a future PSA-restricted
# hardening pass -- one that sets readOnlyRootFilesystem: true on the probe containers, which
# today are all `false` -- has a one-line remedy: mount an emptyDir at /tmp and point this at
# it. Do not remove it on the grounds that /tmp is writable now.
set -u
LC_ALL=C; export LC_ALL          # deterministic glob collation across platforms

JAR=/app/bcce-helper-utility.jar
SCRATCH=${BCCE_DRIVER_SCRATCH:-/tmp/bcce-drivers}
CP=$JAR
SEARCHED=
FOUND=

# An UNMATCHED GLOB STAYS LITERAL in POSIX sh -- there is no nullglob -- so every candidate
# goes through this [ -f ] test before it can reach the classpath. This guard IS the answer to
# "an unmatched glob must not become a literal path on the classpath". Do not replace it with
# `set -f` or a case test.
# PID 1 IN A CONTAINER RECEIVES NO DEFAULT SIGNAL ACTIONS, so a shell with no handler IGNORES
# SIGTERM. `exec` below fixes that -- but only AFTER it runs. This trap covers the glob-and-extract
# window before it. MEASURED in this image: a shell as PID 1 exits 137 after the full grace period,
# against a control where java as PID 1 exits 143 in 1s.
trap 'exit 143' TERM INT

# `set -u` with an empty "$@" is SAFE here and must not be "fixed" to "${@:-}", which would inject
# an empty argument. MEASURED: /bin/sh in this image is bash 4.4.20, and the empty-"$@"-under-set-u
# bug was fixed in bash 4.4.
add() {
  [ -f "$1" ] || return 0
  CP="$CP:$1"
  FOUND="${FOUND:+$FOUND
}$1"
}
note() { SEARCHED="${SEARCHED:+$SEARCHED
}$1"; }

# --- rung 1: standalone. Populated at image-build time from download_dir (D1). -------------
note "/app/drivers/*.jar  (standalone: build/config/configuration.properties download_dir)"
for j in /app/drivers/*.jar; do add "$j"; done

# --- rung 2: cp. global.supplements[], mounted read-only at /app/artifacts/supplements/<id>
#     in ALL THREE delivery modes. -----------------------------------------------------------
note "/app/artifacts/supplements/*/   (cp: global.supplements[])"
for d in /app/artifacts/supplements/*/; do
  [ -d "$d" ] || continue
  id=$(basename "$d")
  # 2a. loose jars at the mount root -- artifactManager fetches by NAME and can land flat.
  for j in "$d"*.jar; do add "$j"; done
  # 2b. the packaged bundle.
  # `head -1` when a mount carries two archives mirrors _ingest_supplements EXACTLY, which is
  # the D2 requirement -- probe and app must choose the same one. Not an oversight.
  t=$(ls -1 "$d"*.tar.gz 2>/dev/null | head -1)
  if [ -n "$t" ]; then
    # IDEMPOTENT, and this is load-bearing. check-db-schema on bcce-is re-invokes this wrapper
    # once per retry -- timeout/retryInterval = 600/5 = 120 by default (bcce-is/values.yaml)
    # -- so extracting per invocation would cost ~124 full unpacks and silently stretch that
    # documented 600 s timeout by ~140 s. Extracting once per CONTAINER is not a narrowing of the
    # unpack: the same full `tar xzf --strip-components=1` still runs, exactly once.
    # THE SENTINEL, NOT THE DIRECTORY, IS THE PROOF. `mkdir -p` succeeds before `tar` runs,
    # so a directory EXISTING says only that an attempt was made. Keying idempotence off
    # `[ ! -d ]` made a failed extraction STICKY (retry skipped) and SILENT (no second
    # warning), while the add-globs below ran regardless and put PARTIALLY-EXTRACTED jars on
    # the classpath -- measured, against the pre-idempotence version as control. The sentinel
    # is written ONLY after tar exits 0, so failure is retried and partial output never counts.
    if [ ! -f "$SCRATCH/$id/.bcce-extracted" ]; then
      if mkdir -p "$SCRATCH/$id" && tar xzf "$t" --strip-components=1 -C "$SCRATCH/$id"; then
        # `true >`, NOT `: >`. DO NOT "SIMPLIFY" THIS BACK TO `:`.
        # `:` is a POSIX SPECIAL BUILT-IN, and a redirection failure on a special built-in
        # EXITS THE SHELL -- so on ENOSPC (the realistic trigger for this whole branch) the
        # wrapper would die right here: no classpath, no `exec java`, no AC-5 diagnostic, and
        # an exit status that collides with HelperUtility's "invalid check type" code.
        # `true` is an ordinary built-in; its redirection failure is just a non-zero status.
        # MEASURED in this image (/bin/sh = bash 4.4.20), redirecting to an unwritable path:
        #     ( : > bad ; echo survived )     -> subshell DIED, echo never ran
        #     ( true > bad ; echo survived )  -> survived, rc=1
        true > "$SCRATCH/$id/.bcce-extracted"
      else
        # Not fatal: fall through to the AC-5 diagnostic, which names what was searched.
        # Re-emitted on EVERY invocation that still has no sentinel -- that is the point.
        echo "WARNING: could not unpack $t into $SCRATCH/$id" >&2
      fi
    fi
    if [ -f "$SCRATCH/$id/.bcce-extracted" ]; then
      # AC 5: lets the diagnostic tell "a bundle was unpacked but holds no driver for this
      # database" from "no bundle at all".
      note "$SCRATCH/$id/jars/*.jar   (unpacked from $t)"
      for j in "$SCRATCH/$id"/jars/*.jar; do add "$j"; done
      for j in "$SCRATCH/$id"/*.jar;      do add "$j"; done
    else
      # The third state, and it must not look like either of the other two.
      note "$SCRATCH/$id/   (bundle $t present but COULD NOT BE UNPACKED)"
    fi
  fi
  # 2c. a pre-extracted jars/ dir, should a future payload ship one.
  for j in "$d"jars/*.jar; do add "$j"; done
done

# Carried into the JVM so DatabaseChecker's AC-5 diagnostic names exactly what was searched and
# what was loaded, from ONE source of truth -- this file. Their ABSENCE is also meaningful: it
# means the JVM was started some other way (`java -jar`), and the diagnostic says so.
BCCE_DRIVER_SEARCH=$SEARCHED; export BCCE_DRIVER_SEARCH
BCCE_DRIVER_CP=$FOUND;        export BCCE_DRIVER_CP

# The main class is duplicated from build.gradle's Main-Class (kept by D11, because nine chart
# call sites still launch with `java -jar`). Two sources of truth, deliberately: change one and
# change the other.
exec java -cp "$CP" com.tibco.bcce.helper.HelperUtility "$@"
