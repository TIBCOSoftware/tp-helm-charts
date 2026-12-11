# Multi-stage build for BCCE Helper Utility (Unified Checker)

# Stage 1: Build the application
FROM gradle:8.14.4-jdk17 AS builder

WORKDIR /build

# Copy Gradle files and download dependencies (cached layer)
COPY build.gradle settings.gradle ./
COPY gradle ./gradle
COPY gradlew ./
RUN dos2unix ./gradlew 2>/dev/null || sed -i 's/\r$//' ./gradlew && \
    chmod +x ./gradlew && \
    ./gradlew dependencies --no-daemon

# Copy source code and build
COPY src ./src
RUN ./gradlew fatJar --no-daemon

# Stage 2: Create runtime image using Eclipse Temurin (OpenJDK) 17
FROM registry.access.redhat.com/ubi8/ubi:8.10-1790754002

# Add labels
LABEL maintainer="TIBCO BCCE Team"
LABEL description="Unified helper utility for BCCE service connectivity checks"
LABEL version="1.8.0"
LABEL checker.types="database,search,checkurl,checkport"

# Create non-root user (matching BCCE conventions)
RUN groupadd bcceGroup --gid 2000
RUN useradd bcceUser --uid 1100 --gid 2000 --no-create-home --no-log-init

# Create app directory
RUN mkdir -p /app

# Copy JDK RPM (must be in build context as jdk-bin.rpm; Eclipse Temurin / OpenJDK 17)
COPY jdk-bin.rpm /app/

# Install JDK, create a stable version-agnostic symlink, clean up in one layer. The symlink
# makes JAVA_HOME independent of the RPM's exact install path (which varies by Temurin build),
# so this does not need editing when the RPM is refreshed.
RUN yum -y install /app/jdk-bin.rpm && \
    JAVA_ACTUAL=$(dirname $(dirname $(readlink -f $(which java)))) && \
    ln -sfn ${JAVA_ACTUAL} /usr/lib/jvm/temurin-17 && \
    rm -f /app/jdk-bin.rpm && \
    yum clean all

ENV JAVA_HOME=/usr/lib/jvm/temurin-17
ENV LANG=en_US.UTF-8
ENV PATH=${JAVA_HOME}/bin:${PATH}

RUN java -version && javac -version

# Copy JAR from builder stage
COPY --from=builder /build/build/libs/bcce-helper-utility-*-all.jar /app/bcce-helper-utility.jar

# Third-party JDBC drivers are NOT bundled. In a STANDALONE build
# build-push-helper.sh -- or build-push-helper.ps1 on Windows, which implements the same
# contract -- stages the operator's download_dir jars here. In a CP/buildpack build the
# directory holds only README.txt -- that path gets its driver from global.supplements[] at
# runtime instead.
#
# THIS COPY'S PRECONDITION IS drivers/README.txt BEING TRACKED IN GIT, and that is the only
# thing making it true. git does not track empty directories, so with drivers/ ignored
# wholesale a fresh clone had no drivers/ and this line failed every bare `docker build .`
# with "failed to compute cache key: /drivers: not found" -- the form QUICKSTART.md,
# README.md and ../README.md all document. .gitignore therefore ignores `drivers/*.jar`,
# not `drivers/`, and every staging script deletes only the jars -- `rm -f drivers/*.jar` in the
# shell path, `Get-ChildItem drivers -Filter *.jar | Remove-Item` in the PowerShell one -- rather
# than removing the directory. Do not "tidy" any of those three back.
COPY drivers/ /app/drivers/

# The ENTRYPOINT is this wrapper, not `java -jar` -- `java -jar` ignores -cp, and the
# driver classpath spans directories no single -cp wildcard can express (Java's wildcard does not
# recurse). The wrapper globs, extracts a supplement bundle if one is mounted, then execs the JVM.
COPY bcce-helper-utility.sh /app/bcce-helper-utility.sh

# Change ownership to non-root user. The chmod is not optional: git stores *.sh as 0644, so the
# wrapper arrives non-executable and the container would fail to start with "permission denied".
RUN chmod 0755 /app/bcce-helper-utility.sh && chown -R bcceUser.bcceGroup /app

# Switch to non-root user
USER bcceUser

# Set working directory
WORKDIR /app

# Set entrypoint (the wrapper, which builds the driver classpath then execs java -cp)
ENTRYPOINT ["/app/bcce-helper-utility.sh"]

# Default command (must specify check type)
# Usage: docker run <image> database|search|checkurl|checkport
CMD []
