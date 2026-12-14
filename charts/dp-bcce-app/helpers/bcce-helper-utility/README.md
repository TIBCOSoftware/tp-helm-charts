# BCCE Helper Utility

Unified connectivity and preflight checker for BCCE services. This single container image consolidates database, search engine, HTTP endpoint, TCP port and storage checks into one utility, with check type selection via environment variable or command-line parameter.

## Features

- **Database Connectivity Check**: Validates connections to MySQL, PostgreSQL, Oracle, and SQL Server
- **Search Engine Check**: Validates Elasticsearch/OpenSearch connectivity
- **URL Connectivity Check**: Validates HTTP/HTTPS endpoint availability with expected status codes
- **Port Connectivity Check**: Validates TCP port connectivity (SSL-bypass for self-signed certificates)
- **Storage Preflight Check**: Validates a mounted store is present, is a directory, and is *provably* writable by the pod's own uid, and names the owner/mode and the fix when it is not
- **Parameter-Driven Selection**: Choose check type via `CHECK_TYPE` environment variable or command-line argument
- **Single Container Image**: Reduces image count and simplifies deployment
- **Retry Logic**: Configurable retry attempts with exponential backoff
- **Base64 Password Support**: Automatically decodes base64-encoded passwords (BCCE convention)
- **Multi-Database Support**: Detects database type from JDBC URL and applies appropriate configuration

## Quick Start

### Build the JAR

```bash
# Linux/Mac
./build.sh

# Windows
.\build.ps1
```

### Run Locally

```bash
# Database check -- this JAR bundles NO JDBC driver, so name yours on -cp.
# `java -jar` IGNORES -cp, which is why this one case cannot use the -jar form.
java -cp build/libs/bcce-helper-utility-1.8.0-all.jar:/path/to/mysql-connector-j-26.10.0.jar \
     com.tibco.bcce.helper.HelperUtility database

# Search engine check
java -jar build/libs/bcce-helper-utility-1.8.0-all.jar search

# URL check
java -jar build/libs/bcce-helper-utility-1.8.0-all.jar checkurl

# Port check
java -jar build/libs/bcce-helper-utility-1.8.0-all.jar checkport

# Storage preflight
STORAGE_MODE=hostPath PATHS=/mnt/bcce/data \
  java -jar build/libs/bcce-helper-utility-1.8.0-all.jar storage
```

### Build Docker Image

The image installs Eclipse Temurin (OpenJDK) 17 from an RPM. Copy the Temurin RPM into the build context as `jdk-bin.rpm`, then build:

```bash
cp /path/to/temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm jdk-bin.rpm
docker build -t bcce-helper-utility:1.8.0 .
```

**What the build does:**

- Installs the JDK from `jdk-bin.rpm` via `yum`
- Auto-detects the actual JDK installation path using `readlink -f $(which java)`
- Creates a stable symlink at `/usr/lib/jvm/temurin-17` pointing to the installed JDK
- Sets `JAVA_HOME=/usr/lib/jvm/temurin-17` and adds it to `PATH`
- Verifies the install with `java -version && javac -version`
- Cleans up the RPM and yum cache in the same layer to minimize image size

**Tag and push:**

```bash
docker build -t <registry>/bcce-helper-utility:1.8.0 .
docker push <registry>/bcce-helper-utility:1.8.0
```

**Configure Helm to use the image:**

The umbrella `bcce/values.yaml` controls which helper utility image all subchart init containers use. Update `global.helperImages.helperUtility` to point at your tag:

```yaml
# bcce/values.yaml
global:
  helperImages:
    helperUtility:
      registry: "<REGISTRY_HOST>:443"
      repository: "bcce-helper-utility"
      tag: "1.8.0"
```

Or override at install time without editing the file:

```bash
helm install bcce ./bcce \
  --set global.helperImages.helperUtility.registry=<REGISTRY_HOST>:443 \
  --set global.helperImages.helperUtility.tag=1.8.0
```

This single value propagates to every init container across all BCCE subcharts.

### Run in Container

```bash
# Database check
docker run --rm \
  -e CHECK_TYPE=database \
  -e DATABASE_URL=jdbc:mysql://db-host:3306/bcce \
  -e DATABASE_USERNAME=bcce_user \
  -e DATABASE_PASSWORD=secret123 \
  bcce-helper-utility:1.8.0

# Search engine check
docker run --rm \
  -e CHECK_TYPE=search \
  -e SEARCH_HOST=elasticsearch \
  -e SEARCH_PORT=9200 \
  -e SEARCH_SCHEMA=http \
  bcce-helper-utility:1.8.0

# URL check
docker run --rm \
  -e CHECK_TYPE=checkurl \
  -e URL=http://localhost:8080/health \
  bcce-helper-utility:1.8.0

# Port check
docker run --rm \
  -e CHECK_TYPE=checkport \
  -e HOST=my-service \
  -e PORT=8080 \
  bcce-helper-utility:1.8.0
```

## Usage

### Command-Line Syntax

```bash
java -jar bcce-helper-utility.jar <check-type> [args...]
```

> **`database` is the exception.** The image ships no JDBC driver, so the database
> check needs one on the classpath and `java -jar` ignores `-cp`. Inside the image the
> ENTRYPOINT `/app/bcce-helper-utility.sh` assembles it for you; outside, use
> `java -cp <jar>:<driver> com.tibco.bcce.helper.HelperUtility database`. Every other check
> type works with `java -jar` unchanged.

**Check Types:**
- `database` or `db` - Database connectivity check
- `search`, `es`, `elasticsearch`, `opensearch` - Search engine check
- `checkurl` or `url` - HTTP endpoint availability check
- `checkport` or `port` - TCP port connectivity check
- `storage` - Storage preflight check (no alias)

### Environment Variable

Set `CHECK_TYPE` to specify the check type:

```bash
export CHECK_TYPE=database
java -jar bcce-helper-utility.jar
```

## Configuration

### Database Checker

**Required Environment Variables:**
- `DATABASE_URL` - JDBC connection URL
- `DATABASE_USERNAME` - Database username
- `DATABASE_PASSWORD` - Database password (supports base64 encoding)

**Optional Environment Variables:**
- `CONNECTION_TIMEOUT` - Connection timeout in seconds (default: 30)
- `RETRY_COUNT` - Number of retry attempts (default: 3)

**Supported Databases:**
- MySQL: `jdbc:mysql://host:3306/database`
- PostgreSQL: `jdbc:postgresql://host:5432/database`
- Oracle: `jdbc:oracle:thin:@host:1521:SID`
- SQL Server: `jdbc:sqlserver://host:1433;databaseName=database`

**Example:**
```bash
DATABASE_URL=jdbc:mysql://mysql-server:3306/bcce
DATABASE_USERNAME=bcce_user
DATABASE_PASSWORD=cGFzc3dvcmQxMjM=  # base64 encoded
CONNECTION_TIMEOUT=30
RETRY_COUNT=5
```

### URL Checker

**Environment Variables:**
- `URL` - HTTP/HTTPS endpoint URL to check
- `HTTP_METHOD` - HTTP method (GET, POST, HEAD), default: GET
- `EXPECTED_STATUS` - Expected HTTP status code(s), default: 200
- `RETRY_INTERVAL` - Seconds between retries, default: 5
- `TIMEOUT` - Total timeout in seconds, default: 300
- `SSL_VERIFY` - Verify SSL certificates, default: true

**Example:**
```bash
CHECK_TYPE=checkurl \
URL=http://service:8080/health \
EXPECTED_STATUS=200 \
RETRY_INTERVAL=5 \
TIMEOUT=300 \
java -jar bcce-helper-utility.jar
```

### Port Checker

**Environment Variables:**
- `HOST` - Target host to check (required)
- `PORT` - Target port to check (1-65535, required)
- `RETRY_INTERVAL` - Seconds between retries, default: 5
- `TIMEOUT` - Total timeout in seconds, default: 300

**Features:**
- TCP socket connection test (no SSL certificate validation)
- Useful for SSL-enabled services with self-signed certificates
- Simple port availability check without HTTP overhead

**Example:**
```bash
CHECK_TYPE=checkport \
HOST=my-service \
PORT=8080 \
RETRY_INTERVAL=5 \
TIMEOUT=300 \
java -jar bcce-helper-utility.jar
```

**Use Case - Self-Signed Certificates:**
When a service uses HTTPS with self-signed certificates, URL-based health checks will fail with certificate validation errors. The checkport functionality bypasses this by checking only if the port is accepting TCP connections.

```bash
# Before (fails with SSL cert errors)
CHECK_TYPE=checkurl URL=https://service:7070/health

# After (works with self-signed certs)
CHECK_TYPE=checkport HOST=service PORT=7070
```

### Search Checker

**Required Environment Variables:**
- `SEARCH_HOST` - Search engine host

**Optional Environment Variables:**
- `SEARCH_TYPE` - Search engine type (elasticsearch or opensearch), default: elasticsearch
- `SEARCH_SCHEMA` - Connection schema (http or https), default: http
- `SEARCH_PORT` - Search engine port, default: 9200
- `SEARCH_USERNAME` - Username for authentication (optional)
- `SEARCH_PASSWORD` - Password for authentication (optional, supports base64)
- `SEARCH_API_KEY_ID` - API-Key id (optional; BCCE-6043, ES9 authMode=apiKey)
- `SEARCH_API_KEY` - API-Key secret (optional; takes precedence over SEARCH_USERNAME/SEARCH_PASSWORD when both are set)
- `CONNECTION_TIMEOUT` - Connection timeout in seconds, default: 30
- `RETRY_COUNT` - Number of retry attempts, default: 3
- `SSL_VERIFY` - Enable SSL hostname verification, default: true (BCCE-6048: under the Helm
  chart's `check-search-connectivity` init container, this env var is sourced from
  `global.elasticsearch.opensearchSslHostVerification`, whose chart default is now `"false"` —
  the code's own built-in default of `true` only applies when the variable is left completely
  unset, which does not happen when this checker runs inside that init container)

**Example:**
```bash
SEARCH_TYPE=elasticsearch
SEARCH_SCHEMA=https
SEARCH_HOST=es-cluster.example.com
SEARCH_PORT=9200
SEARCH_USERNAME=elastic
SEARCH_PASSWORD=ZWxhc3RpY3B3ZA==  # base64 encoded
SSL_VERIFY=false
CONNECTION_TIMEOUT=30
RETRY_COUNT=5
```

## Kubernetes Usage

### Init Container Example (Database Check)

```yaml
initContainers:
- name: wait-for-database
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "database"
  - name: DATABASE_URL
    value: "jdbc:mysql://mysql-service:3306/bcce"
  - name: DATABASE_USERNAME
    valueFrom:
      secretKeyRef:
        name: bcce-db-secret
        key: username
  - name: DATABASE_PASSWORD
    valueFrom:
      secretKeyRef:
        name: bcce-db-secret
        key: password
  - name: RETRY_COUNT
    value: "10"
  - name: CONNECTION_TIMEOUT
    value: "30"
```

### Init Container Example (EMS Check)

```yaml
initContainers:
- name: wait-for-ems
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "ems"
  - name: CMS_HOST
    value: "bcce-cms"
  - name: CMS_PORT
    value: "8080"
  - name: CMS_SCHEMA
    value: "http"
  - name: MAX_RETRIES
    value: "30"
  - name: RETRY_DELAY
    value: "10"
```

### Init Container Example (Search Check)

```yaml
initContainers:
- name: wait-for-search
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "search"
  - name: SEARCH_HOST
    value: "elasticsearch-master"
  - name: SEARCH_PORT
    value: "9200"
  - name: SEARCH_SCHEMA
    value: "http"
```

### Init Container Example (URL Check)

```yaml
initContainers:
- name: wait-for-service
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "checkurl"
  - name: URL
    value: "http://my-service:8080/health"
  - name: EXPECTED_STATUS
    value: "200"
  - name: RETRY_INTERVAL
    value: "5"
  - name: TIMEOUT
    value: "300"
```

### Init Container Example (Port Check - Self-Signed SSL)

```yaml
initContainers:
- name: wait-for-secure-service
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "checkport"
  - name: HOST
    value: "bcce-cms"
  - name: PORT
    value: "6070"
  - name: RETRY_INTERVAL
    value: "5"
  - name: TIMEOUT
    value: "300"
```

## Exit Codes

- **0** - Check successful
- **1** - Check failed or error occurred
- **2** - Invalid check type or configuration

## Architecture

```
bcce-helper-utility/
├── src/main/java/com/tibco/bcce/helper/
│   ├── HelperUtility.java          # Main entry point with routing
│   └── checker/
│       ├── DatabaseChecker.java    # Database connectivity logic
│       ├── EmsChecker.java         # EMS connectivity logic
│       └── SearchChecker.java      # Search engine connectivity logic
├── build.gradle                     # Gradle build configuration
├── settings.gradle
├── Dockerfile                       # Multi-stage build using Temurin/OpenJDK RPM (readlink + symlink install)
├── build.sh                         # Linux/Mac build script
├── build.ps1                        # Windows build script
└── README.md                        # This file
```

## Dependencies

- **Java 17** - Runtime environment
- **MySQL Connector/J 8.4.0** - MySQL JDBC driver
- **PostgreSQL JDBC 42.7.1** - PostgreSQL database driver
- **Oracle JDBC 23.26.3.0.0** - Oracle database driver
- **SQL Server JDBC 12.6.1** - Microsoft SQL Server driver
- **Elasticsearch REST Client 7.17.18** - Search engine client (compatible with OpenSearch)
- **Apache HttpClient 4.5.14** - HTTP client for EMS checks
- **SLF4J 1.7.36** - Logging framework

## Development

### Build from Source

```bash
# Clone repository
cd deployment/helm/bcce/helpers/bcce-helper-utility

# Build with Gradle
./gradlew clean build fatJar

# Run tests (if available)
./gradlew test
```

### Adding New Checkers

1. Create new checker class in `src/main/java/com/tibco/bcce/helper/checker/`
2. Implement `public static void main(String[] args)` method
3. Add routing logic in `HelperUtility.java` main method
4. Add dependencies to `build.gradle` if needed
5. Update this README with configuration and examples

## Troubleshooting

### Issue: "Invalid check type"
- **Cause**: Missing or incorrect CHECK_TYPE value
- **Solution**: Set CHECK_TYPE to one of: database, ems, search

### Issue: "Connection timeout"
- **Cause**: Target service not reachable or slow to respond
- **Solution**: Increase CONNECTION_TIMEOUT or check network connectivity

### Issue: "Base64 decode error"
- **Cause**: Password contains special characters but isn't base64
- **Solution**: Either base64-encode the password or ensure it's properly escaped

### Issue: "SSL certificate error"
- **Cause**: Self-signed certificates or SSL verification issues
- **Solution**: Set SSL_VERIFY=false for search checks (not recommended for production)

## License

Copyright © 2024 TIBCO Software Inc. All rights reserved.

## Support

For issues or questions:
- File an issue in the BCCE repository
- Contact TIBCO BCCE support team
- Check BCCE documentation at https://docs.tibco.com/products/tibco-businessconnect-container-edition

## Version History

### 1.8.0 (2026)
- Version aligned with BCCE 1.8.0 release

### 1.0.0 (2024)
- Initial release with unified checker architecture
- Database checker: MySQL, PostgreSQL, Oracle, SQL Server support
- EMS checker: CMS JMS API validation
- Search checker: Elasticsearch/OpenSearch support
- Parameter-driven check type selection
- Base64 password decoding
- Configurable retry logic
