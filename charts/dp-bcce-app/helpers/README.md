# BCCE Helper Utility - Build Documentation

This directory contains the BCCE Helper Utility, a consolidated container image used by BCCE Helm charts as init containers for dependency validation.

## Overview

The BCCE Helper Utility is a lightweight container that validates multiple types of dependencies (database, search, EMS) before starting main application containers. It ensures that all required services are available before deployment proceeds.

## Available Helper Utility

### BCCE Helper Utility (`bcce-helper-utility`)

**Purpose**: Consolidated utility for validating JDBC database, Elasticsearch/OpenSearch, and TIBCO EMS connectivity

> ### ⚠ This image ships WITHOUT third-party JDBC drivers
>
> It follows the same rule every BCCE **service** image follows: the drivers are stripped and
> the operator supplies their own ("strip-then-customer-download", BCCE-5738). Oracle's ojdbc
> is OTN-licensed and not freely redistributable, and the helper was republishing 18.7 MB of
> it on every build, to both the standalone and the CP lines.
>
> The driver is resolved **at runtime**, from the same place the service containers get theirs:
>
> | install mode | source | who puts it there |
> |---|---|---|
> | **standalone** | `/app/drivers/*.jar` | `build-push-helper.sh` — or `build-push-helper.ps1` on Windows, which implements the same contract — at image-build time, from the `download_dir` in `build/config/configuration.properties`. **The build fails** if none of the four jars is present — it will not produce an image that fails later at init. ⚠ **Rebuild the helper whenever you rebuild the service images**: `build-images.sh` and this script make two independent passes over the same `download_dir`, so refreshing a jar between the two leaves the probe testing a different driver version from the one the application loads. |
> | **cp** | `/app/artifacts/supplements/<id>/` | the instance's `global.supplements[]` bundle, mounted read-only, in all three delivery modes. One wizard upload serves the probe and the service containers alike. |
>
> The ENTRYPOINT is `/app/bcce-helper-utility.sh`, not `java -jar`: `java -jar` ignores `-cp`,
> and Java's classpath wildcard does not recurse, so the driver classpath cannot be expressed
> as a single `-cp` string. The wrapper globs both locations, unpacks a supplement bundle into
> `/tmp/bcce-drivers` (once per container; override with `BCCE_DRIVER_SCRATCH`) exactly the way
> the service's own ingest does, and then `exec`s the JVM with `-cp`.
>
> If it finds nothing, the probe **fails** with a message naming the database type, the driver
> class, every directory searched and the remedy for the install mode — not a
> `ClassNotFoundException` stack trace. See `../SUPPLEMENTS.md` §7a.

**Location**: `bcce-helper-utility/`

**Technology**: Java 17 (Eclipse Temurin / OpenJDK)

**Used By**:
- bcce-cms
- bcce-is
- bcce-as

**Current Version**: 1.8.0

**Image**: `<REGISTRY_HOST>:443/bcce-helper-utility:1.8.0`

**Features**:
- Multi-database JDBC support (MySQL, PostgreSQL, Oracle, SQL Server) — the *checker* supports
  all four; the **driver for the one in use is supplied at runtime**, not bundled (see above)
- Elasticsearch and OpenSearch connectivity validation
- TIBCO EMS connectivity validation
- Schema table existence validation
- Configurable retry mechanism with exponential backoff
- Base64 password decoding
- Detailed connection logging
- Non-root user execution (UID 1100, GID 2000)

**Supported Check Types**:
- `database` - JDBC database connectivity
- `search` - Elasticsearch/OpenSearch connectivity (never invoked when the transaction store is rdbms — BCCE-6370)
- `ems` - TIBCO EMS server connectivity

---

## Building the Helper Utility

### Prerequisites

- **Docker** or **Podman** installed
- **OpenJDK 17 RPM** — Eclipse Temurin 17, e.g. `temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm`.
  The `Dockerfile` installs it from the build context under the fixed name `jdk-bin.rpm`
  (`build-push-helper.sh` / `build-push-helper.ps1` copy it there for you).

**For Local Build Method Only (optional):**
- **Java 17** (for local source compilation)
- **Gradle 8.14+** (or use included wrapper)

### Build Methods

Two build methods are available:

#### Method 1: Docker-only (Default - Recommended)
Builds the helper utility inside Docker without requiring Java on the host machine.

**Pros:**
- No prerequisite installations needed (Java not required on host)
- Builds are consistent and isolated in the container
- Best for one-time or CI/CD builds
- Faster for those without Java installed

**Cons:**
- Slower on first run (downloads gradle Docker image ~500MB)
- Rebuilds always compile from scratch

**Usage:**
```powershell
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0"
# OR explicitly:
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0" -BuildMethod docker
```

#### Method 2: Local Build
Compiles the source code locally (requires Java 17), then builds the Docker image.

**Pros:**
- Faster for iterative development (reuses compiled artifacts)
- Useful if you're modifying helper utility source code
- Can cache Gradle dependencies for faster rebuilds

**Cons:**
- Requires Java 17 to be installed on your host machine
- Requires Gradle installed or configuration
- Platform-specific build artifacts

**Usage:**
```powershell
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0" -BuildMethod local
```

### Quick Build

**Windows PowerShell (pwsh - PowerShell 7+):**
```powershell
cd helpers
# Docker method (no Java required)
pwsh -File .\build-push-helper.ps1

# With custom parameters
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0" -Push

# With local build method (requires Java 17)
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0" -BuildMethod local -Push
```

**⚠️ Important for Windows Users:**
Always use `pwsh` (PowerShell 7+) to run the script, NOT `powershell.exe` (Windows PowerShell 5.1). Windows PowerShell 5.1 has caching issues that prevent it from reading the updated script correctly.

**Linux/Mac:**
```bash
cd helpers
./build-push-helper.sh

# With custom registry and tag
REGISTRY=myregistry.azurecr.io TAG=1.8.0 ./build-push-helper.sh

# Build and push to registry
REGISTRY=myregistry.azurecr.io TAG=1.8.0 PUSH=true ./build-push-helper.sh
```

**Windows PowerShell:**
```powershell
cd helpers
pwsh -File .\build-push-helper.ps1

# With custom parameters (docker-only, recommended)
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0" -Push

# With local build method (requires Java 17)
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.8.0" -BuildMethod local -Push
```

### Individual Utility Build

**Linux/Mac:**
```bash
cd bcce-helper-utility
./build.sh

# With custom registry and tag
IMAGE_NAME=bcce-helper-utility IMAGE_TAG=1.8.0 REGISTRY=myregistry.azurecr.io ./build.sh
```

**Windows PowerShell:**
```powershell
cd bcce-helper-utility
.\build.ps1

# With custom parameters
$env:IMAGE_NAME = "bcce-helper-utility"
$env:IMAGE_TAG = "1.8.0"
$env:REGISTRY = "myregistry.azurecr.io"
.\build.ps1
```

### Build Configuration

Environment variables for customizing builds:

| Variable | Default | Description |
|----------|---------|-------------|
| `IMAGE_NAME` | `bcce-helper-utility` | Docker image name (without registry) |
| `IMAGE_TAG` | `1.8.0` | Docker image tag/version |
| `REGISTRY` | `<REGISTRY_HOST>:443` | Container registry URL |
| `PUSH` | `false` | Push images to registry after building |

### Build Examples

**Example 1: Build with specific tag**
```bash
TAG=1.8.0 ./build-push-helper.sh
```

**Example 2: Build and push to Azure Container Registry**
```bash
REGISTRY=myacr.azurecr.io TAG=1.8.0 PUSH=true ./build-push-helper.sh
```

**Example 3: Build for specific architecture**
```bash
# Build bcce-helper-utility for ARM64
cd bcce-helper-utility
docker buildx build --platform linux/arm64 -t bcce-helper-utility:1.8.0-arm64 .
```

---

## Using Built Images in Helm Deployment

The umbrella `bcce/values.yaml` configures the helper utility image under `global.helperImages.helperUtility`. All subchart init containers pull from this single entry.

### Option 1: Update Global Values

Edit `bcce/values.yaml`:

```yaml
global:
  helperImages:
    helperUtility:
      registry: "<REGISTRY_HOST>:443"
      repository: "bcce-helper-utility"
      tag: "1.8.0"
```

### Option 2: Override via Command Line

```bash
helm install bcce ./bcce \
  --set global.helperImages.helperUtility.tag=1.8.0
```

### Option 3: Custom Values File

Create `custom-helpers.yaml`:
```yaml
global:
  helperImages:
    helperUtility:
      registry: "<REGISTRY_HOST>:443"
      repository: "bcce-helper-utility"
      tag: "1.8.0"
```

Then deploy:
```bash
helm install bcce ./bcce -f custom-helpers.yaml
```

---

## Testing Helper Utility Locally

### Test Database Connectivity

> **⚠ A `database` check needs a driver mounted at `/app/drivers`.** An image built
> by `build-push-helper.sh` or `build-push-helper.ps1` already carries the operator's jars there;
> one built by the buildpack (the CP line) does not, and in a cluster it gets them from the
> instance's supplements mount instead. For a local `docker run` against a buildpack image,
> bind-mount a directory holding the driver — that is what the `-v` below is for. Without it the
> container exits 1 with "NO JDBC DRIVER ON THE CLASSPATH", which is the correct answer, not a bug.

**MySQL:**
```bash
docker run --rm \
  -v "$HOME/jdbc:/app/drivers:ro" \
  -e DATABASE_URL="jdbc:mysql://mysql-host:3306/test" \
  -e DATABASE_USERNAME="root" \
  -e DATABASE_PASSWORD="password" \
  bcce-helper-utility:1.8.0 database
```

**Oracle:**
```bash
docker run --rm \
  -v "$HOME/jdbc:/app/drivers:ro" \
  -e DATABASE_URL="jdbc:oracle:thin:@oracle-host:1521:ORCL" \
  -e DATABASE_USERNAME="system" \
  -e DATABASE_PASSWORD="password" \
  bcce-helper-utility:1.8.0 database
```

**SQL Server:**
```bash
docker run --rm \
  -v "$HOME/jdbc:/app/drivers:ro" \
  -e DATABASE_URL="jdbc:sqlserver://sqlserver-host:1433;databaseName=test" \
  -e DATABASE_USERNAME="sa" \
  -e DATABASE_PASSWORD="password" \
  bcce-helper-utility:1.8.0 database
```

**Reproducing what a CP pod sees** — mount a real supplements bundle the way the chart does, and
the wrapper will unpack it and find the driver itself:

```bash
docker run --rm \
  -v "$PWD/bundle:/app/artifacts/supplements/jdbc:ro" \
  -e DATABASE_URL="jdbc:mysql://mysql-host:3306/test" \
  -e DATABASE_USERNAME="root" -e DATABASE_PASSWORD="password" \
  -e BCCE_INSTALL_MODE=cp \
  bcce-helper-utility:1.8.0 database
# ./bundle holds TIB_bcce-supplements_<v>.tar.gz + supplements.json, exactly as the
# bcce-supplements image ships them.
```

### Test Search Connectivity

**Elasticsearch:**
```bash
docker run --rm \
  -e SEARCH_HOST="elasticsearch-host" \
  -e SEARCH_PORT="9200" \
  -e SEARCH_PROTOCOL="http" \
  bcce-helper-utility:1.8.0 search
```

**OpenSearch:**
```bash
docker run --rm \
  -e SEARCH_HOST="opensearch-host" \
  -e SEARCH_PORT="9200" \
  -e SEARCH_PROTOCOL="https" \
  bcce-helper-utility:1.8.0 search
```

### Test EMS Connectivity

```bash
docker run --rm \
  -e EMS_HOST="ems-broker-host" \
  -e EMS_PORT="7222" \
  -e EMS_USERNAME="admin" \
  -e EMS_PASSWORD="password" \
  bcce-helper-utility:1.8.0 ems
```

### Test Schema Validation

```bash
docker run --rm \
  -e DATABASE_URL="jdbc:mysql://mysql-host:3306/test" \
  -e DATABASE_USERNAME="root" \
  -e DATABASE_PASSWORD="password" \
  -e CHECK_TABLE="BC_AS_VERSION_INFO" \
  bcce-helper-utility:1.8.0 database
```

---

## Troubleshooting

### Build Failures

**Issue**: Docker build fails with "JDK RPM not found"

**Solution**:
```bash
# Copy the OpenJDK (Eclipse Temurin) 17 RPM into the build context as jdk-bin.rpm
cp /path/to/temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm ./bcce-helper-utility/jdk-bin.rpm
```

**Issue**: "docker: command not found"

**Solution**: Install Docker or use Podman as alternative
```bash
# Using Podman instead
alias docker=podman
./build-push-helper.sh
```

### Runtime Issues

**Issue**: Init container times out waiting for database

**Solution**: Adjust timeout in Helm values
```yaml
bcce-cms:
  database:
    connectivity:
      timeout: 60  # Increase from default 30 seconds
      retries: 5   # More retry attempts
```

**Issue**: Authentication failures in connection checker

**Solution**: Verify credentials are properly base64 encoded
```bash
# Check if password needs encoding
echo -n "mypassword" | base64
# Output: bXlwYXNzd29yZA==
```

**Issue**: Image pull errors from private registry

**Solution**: Ensure registry credentials are set
```yaml
global:
  imageCredentials:
    create: true
    registry: "myregistry.azurecr.io"
    username: "username"
    password: "password"
```

---

## Pushing Images to Private Registry

### Docker Registry Login

```bash
# Login to registry
docker login <REGISTRY_HOST>:443
# Enter username and password when prompted

# Or for Azure Container Registry
az acr login --name myregistry
```

### Push Individual Image

```bash
# Push bcce-helper-utility
docker tag bcce-helper-utility:1.8.0 myregistry.azurecr.io/bcce-helper-utility:1.8.0
docker push myregistry.azurecr.io/bcce-helper-utility:1.8.0
```

### Push All Images

Use the master build script with PUSH flag:

```bash
REGISTRY=myregistry.azurecr.io TAG=1.8.0 PUSH=true ./build-push-helper.sh
```

---

## Image Architecture and Support

### Supported Platforms

- **Linux x86_64 (AMD64)**: Fully supported - primary build target
- **Linux ARM64**: Supported with Docker Buildx
- **Windows**: Windows containers supported for .NET-based helpers (if added)

### Building for Specific Architectures

```bash
# Build for multiple architectures and push to registry
docker buildx build --platform linux/amd64,linux/arm64 \
  -t myregistry.azurecr.io/bcce-helper-utility:1.8.0 \
  --push \
  ./bcce-helper-utility
```

---

## Security Considerations

### Non-Root User Execution

All helper images run as non-root user for security:
- **UID**: 1100
- **GID**: 2000

`bcce-helper-utility` sets this itself (`useradd bcceUser --uid 1100 --gid 2000`,
`USER bcceUser`), so containers running it do **not** restate the identity in the
chart — they inherit it from the pod, which says the same thing. The two exceptions are
`wait-for-cms` in `bcce-as` and `bcce-pmp`, whose **pods** run uid 1000 (Node images);
there the container must override, or it inherits a uid this image has no entry for.

### Container Hardening

Helper containers carry these three fields explicitly, because
`allowPrivilegeEscalation`, `capabilities` and `readOnlyRootFilesystem` are
container-only in the Kubernetes API and are never inherited from the pod:

```yaml
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop:
    - ALL
  readOnlyRootFilesystem: false
```

> **`readOnlyRootFilesystem` is `false`, not `true`.** An earlier revision of this
> section was headed "Read-Only Filesystem" and claimed helper containers "use read-only
> filesystems where possible" with `readOnlyRootFilesystem: true`. No helper container in
> the chart has ever set that — every one is `false`, matching the rest of the fleet.
> Turning it on is a separate exercise (it needs writable `emptyDir` mounts for anything
> the helpers write, e.g. `/tmp/cms-check-result`) and PSA `restricted` does not require
> it. The one container in the chart that genuinely runs read-only is the **fluent-bit**
> sidecar, which is not a helper image.

### Secret Handling

Database passwords and credentials are passed via environment variables:
- Use Kubernetes Secrets for sensitive data
- Never hardcode credentials in images
- Base64-encode passwords for BCCE compatibility

---

## Maintenance and Updates

### Updating Dependencies

The utility's own dependencies (Elasticsearch REST client, Apache HTTP components, slf4j) are
updated via Gradle:

```bash
cd bcce-helper-utility
./gradlew dependencyUpdates
./gradlew update  # Apply updates
```

**JDBC drivers are NOT among them and must never be added back.** There is no
`implementation` line for mysql / oracle / mssql / postgresql in `build.gradle`, deliberately —
re-adding one would put this probe back on a driver the application does not have, which is the
version-skew false positive BCCE-6142 argued against. To change the driver version:

| install mode | what to change |
|---|---|
| **standalone** | the `*_jar` entries in `build/config/configuration.properties`, plus the jar in `download_dir`. The same file drives the service images, so probe and application move together. |
| **cp** | the supplements bundle (`tp-iapp-bc-buildpack/protocol-image-builder/bcce-supplements`) or the operator's wizard upload. |

### Rebuilding Images with Updated Dependencies

```bash
# Clean old build
rm -rf bcce-helper-utility/build

# Rebuild with fresh dependencies
TAG=1.8.0 ./build-push-helper.sh
```

### Version Management

Use semantic versioning for images:
- **1.0.0**: Initial release
- **1.0.1**: Patch (bug fixes)
- **1.1.0**: Minor (new features)
- **2.0.0**: Major (breaking changes)

---

## Multi-Architecture Builds with Docker Buildx

### Setup Buildx

```bash
# Create builder with multiple platforms
docker buildx create --name multi-arch --platform linux/amd64,linux/arm64

# Use the builder
docker buildx use multi-arch
```

### Build All Helpers for Multiple Architectures

```bash
# Build and push
docker buildx build --platform linux/amd64,linux/arm64 \
  -t myregistry.azurecr.io/bcce-helper-utility:1.8.0 \
  --push \
  ./bcce-helper-utility
```

---

## Additional Resources

- [Docker Official Documentation](https://docs.docker.com/)
- [Java JDBC Documentation](https://docs.oracle.com/javase/tutorial/jdbc/)
- [Kubernetes Init Containers](https://kubernetes.io/docs/concepts/workloads/pods/init-containers/)
- [Helm Chart Best Practices](https://helm.sh/docs/chart_best_practices/)

---

## Support and Troubleshooting

For issues or questions:

1. Check logs from init container:
   ```bash
   kubectl logs <pod-name> -c <init-container-name>
   ```

2. Verify image availability:
   ```bash
   docker images | grep bcce-helper-utility
   ```

3. Test image locally before deployment (a `database` check needs a driver —
   bind-mount one, or expect the "NO JDBC DRIVER ON THE CLASSPATH" diagnostic):
   ```bash
   docker run --rm -v "$HOME/jdbc:/app/drivers:ro" \
     -e DATABASE_URL=... -e DATABASE_USERNAME=... -e DATABASE_PASSWORD=... \
     bcce-helper-utility:1.8.0 database
   ```

4. Review Helm values for correct image references:
   ```bash
   helm values <release-name>
   ```

---

## License

TIBCO BCCE Helper Images are provided as part of the BCCE Helm Charts.

Refer to the main BCCE project LICENSE for details.
