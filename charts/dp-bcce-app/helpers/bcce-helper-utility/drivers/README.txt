This directory is the helper utility's JDBC driver classpath (/app/drivers).

The image deliberately ships WITHOUT third-party JDBC drivers, exactly as the bcce-is,
bcce-ps and bcce-cms service images do -- Oracle's ojdbc in particular is OTN-licensed and
not freely redistributable.

  standalone : helpers/build-push-helper.sh -- or helpers/build-push-helper.ps1 on Windows,
               which implements the same contract -- copies the jars named in
               build/config/configuration.properties (download_dir) in here at build time,
               and removes them again when the build finishes.
  cp         : this directory holds only this file. The driver arrives at runtime from the
               instance's global.supplements[] bundle, mounted read-only at
               /app/artifacts/supplements/<id>, and /app/bcce-helper-utility.sh puts it on
               the classpath.

WHY THIS FILE IS TRACKED IN GIT, AND MUST STAY TRACKED
The Dockerfile does `COPY drivers/ /app/drivers/`. git does not track empty directories, so
without a file here a fresh clone has no drivers/ at all and every bare `docker build .` --
the form documented in QUICKSTART.md, README.md and helpers/README.md -- fails with
"failed to compute cache key: /drivers: not found" before any layer is built. .gitignore
ignores `drivers/*.jar`, not `drivers/`, for exactly this reason: the jars must never be
committed and this file must always be present.

Do not add a jar here by hand, and do not delete this file.
