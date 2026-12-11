# BCCE Helper Utility - Quick Reference

## Overview
Unified connectivity checker combining database, search engine, URL, and port checks into a single container image.

## Project Structure
```
bcce-helper-utility/
├── src/main/java/com/tibco/bcce/helper/
│   ├── HelperUtility.java                    # Main entry point with routing
│   └── checker/
│       ├── DatabaseChecker.java              # Database connectivity (MySQL, PostgreSQL, Oracle, SQL Server)
│       ├── SearchChecker.java                # Elasticsearch/OpenSearch connectivity
│       ├── UrlChecker.java                   # HTTP/HTTPS endpoint availability check
│       └── PortChecker.java                  # TCP port connectivity check
├── build.gradle                              # All dependencies consolidated
├── settings.gradle                           # Project settings
├── Dockerfile                                # Multi-stage build (Gradle + JRE 17)
├── build.sh                                  # Linux/Mac build script
├── build.ps1                                 # Windows PowerShell build script
├── gradlew / gradlew.bat                     # Gradle wrapper
├── .gitignore                                # Build artifacts exclusions
├── .gitattributes                            # Line ending normalization
└── README.md                                 # Comprehensive documentation
```

## Build Status
✅ **Build Successful**
- JAR Size: ~16 MB (with all dependencies)
- Output: `build/libs/bcce-helper-utility-1.8.0-all.jar`
- Java Version: 17
- Gradle Version: 7.6.4

## Quick Build Commands

### Build JAR
```powershell
# Windows
cd deployment/helm/bcce/helpers/bcce-helper-utility
.\build.ps1

# Linux/Mac
cd deployment/helm/bcce/helpers/bcce-helper-utility
./build.sh
```

### Build Docker Image
```bash
# Copy the Temurin (OpenJDK) 17 RPM into the build context as jdk-bin.rpm first
cp /path/to/temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm jdk-bin.rpm

# Build image
docker build -t bcce-helper-utility:1.8.0 .
```

## Usage Examples

### Command Line (Local JAR)
```bash
# Database check -- no JDBC driver is bundled, and `java -jar` ignores -cp.
java -cp bcce-helper-utility-1.8.0-all.jar:/path/to/mysql-connector-j-26.10.0.jar \
     com.tibco.bcce.helper.HelperUtility database

# Search check
java -jar bcce-helper-utility-1.8.0-all.jar search

# URL check
java -jar bcce-helper-utility-1.8.0-all.jar checkurl

# Port check
java -jar bcce-helper-utility-1.8.0-all.jar checkport

# Storage preflight
STORAGE_MODE=hostPath PATHS=/mnt/bcce/data \
  java -jar bcce-helper-utility-1.8.0-all.jar storage
```

### Kubernetes Init Container (Database)
```yaml
initContainers:
- name: wait-for-db
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "database"
  - name: DATABASE_URL
    value: "jdbc:mysql://mysql:3306/bcce"
  - name: DATABASE_USERNAME
    valueFrom:
      secretKeyRef:
        name: db-secret
        key: username
  - name: DATABASE_PASSWORD
    valueFrom:
      secretKeyRef:
        name: db-secret
        key: password
```

### Kubernetes Init Container (EMS)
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
```

### Kubernetes Init Container (Search)
```yaml
initContainers:
- name: wait-for-search
  image: bcce-helper-utility:1.8.0
  env:
  - name: CHECK_TYPE
    value: "search"
  - name: SEARCH_HOST
    value: "elasticsearch"
  - name: SEARCH_PORT
    value: "9200"
```

### Kubernetes Init Container (URL Check)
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
```

### Kubernetes Init Container (Port Check - Self-Signed SSL)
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
```

## Configuration Quick Reference

### Database Checker
| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| CHECK_TYPE | Yes | - | Set to `database` or `db` |
| DATABASE_URL | Yes | - | JDBC URL (jdbc:mysql://...) |
| DATABASE_USERNAME | Yes | - | Database username |
| DATABASE_PASSWORD | Yes | - | Password (supports base64) |
| CONNECTION_TIMEOUT | No | 30 | Timeout in seconds |
| RETRY_COUNT | No | 3 | Number of retries |

### EMS Checker
| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| CHECK_TYPE | Yes | - | Set to `ems` (DEPRECATED - No longer supported) |
| CMS_SCHEMA | No | http | http or https |
| CMS_HOST | No | bcce-cms | CMS hostname |
| CMS_PORT | No | 8080 | CMS port |
| MAX_RETRIES | No | 30 | Max retry attempts |
| RETRY_DELAY | No | 10 | Delay between retries (seconds) |

### URL Checker
| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| CHECK_TYPE | Yes | - | Set to `checkurl` or `url` |
| URL | Yes | - | HTTP/HTTPS endpoint URL |
| HTTP_METHOD | No | GET | HTTP method (GET, POST, HEAD) |
| EXPECTED_STATUS | No | 200 | Expected HTTP status code |
| RETRY_INTERVAL | No | 5 | Seconds between retries |
| TIMEOUT | No | 300 | Total timeout in seconds |
| SSL_VERIFY | No | true | Verify SSL certificates |

### Port Checker
| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| CHECK_TYPE | Yes | - | Set to `checkport` or `port` |
| HOST | Yes | - | Target host to check |
| PORT | Yes | - | Target port (1-65535) |
| RETRY_INTERVAL | No | 5 | Seconds between retries |
| TIMEOUT | No | 300 | Total timeout in seconds |
| CMS_PORT | No | 8080 | CMS port |
| MAX_RETRIES | No | 30 | Max retry attempts |
| RETRY_DELAY | No | 10 | Delay between retries (seconds) |

### Storage Checker
Proves a mounted store is present, is a directory and is writable BY WRITING -- never
`File.canWrite()`, which lies under supplemental groups -- then stats the probe file back to
catch uid squashing. On failure it prints one line naming the effective uid/gid/groups, the
directory's real owner and mode, and the remediation command, and then fails; it deliberately
does not repair the mount.

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| CHECK_TYPE | Yes | - | Set to `storage` (no alias) |
| STORAGE_MODE | Yes | - | `hostPath`, `pvc` or `emptyDir`. Selects the mode-specific notes and remediation advice; an unknown value is a usage error, never a silent default |
| PATHS | Yes | - | Comma-separated absolute store roots. A PATHS root is NEVER created -- a missing one means the volume did not mount |
| REQUIRE_SUBDIRS | No | - | Comma-separated subdirectory names required under every path |
| CREATE_MISSING | No | false | Create missing REQUIRE_SUBDIRS entries |
| EXPECTED_ACCESS_MODE | No | - | pvc only. Parsed and reported; the comparison itself is deferred to BCCE-6027 P2-T5 and is reported as unchecked rather than silently passed |
| FAIL_CLOSED | No | true | `false` reports and exits 0. Governs CHECK results only -- a usage error still exits 2 |
| RETRY_INTERVAL | No | 5 | Seconds between attempts |
| TIMEOUT | No | 60 | Total seconds before giving up |
| RESULT_FILE | No | - | Path to write OK/FAIL |

Exit codes: `0` pass (or fail with FAIL_CLOSED=false), `1` check failed, `2` usage error.

### Search Checker
| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| CHECK_TYPE | Yes | - | Set to `search` or `es` |
| SEARCH_HOST | Yes | - | Elasticsearch/OpenSearch host |
| SEARCH_TYPE | No | elasticsearch | elasticsearch or opensearch |
| SEARCH_SCHEMA | No | http | http or https |
| SEARCH_PORT | No | 9200 | Search engine port |
| SEARCH_USERNAME | No | - | Username (if auth enabled) |
| SEARCH_PASSWORD | No | - | Password (supports base64) |
| SEARCH_API_KEY_ID | No | - | API-Key id (BCCE-6043, ES9 authMode=apiKey) |
| SEARCH_API_KEY | No | - | API-Key secret; takes precedence over SEARCH_USERNAME/SEARCH_PASSWORD when both are set |
| CONNECTION_TIMEOUT | No | 30 | Timeout in seconds |
| RETRY_COUNT | No | 3 | Number of retries |
| SSL_VERIFY | No | true (see note) | Verify SSL certificates — BCCE-6048: under Helm's `check-search-connectivity` init container this is sourced from `global.elasticsearch.opensearchSslHostVerification`, chart default now `"false"` |

## Key Dependencies
- MySQL Connector/J 8.4.0
- Oracle JDBC 23.26.3.0.0
- SQL Server JDBC 12.6.1
- Elasticsearch REST Client 7.17.18
- Apache HttpClient 4.5.14
- SLF4J 1.7.36

## Exit Codes
- **0** - Check successful
- **1** - Check failed or error occurred
- **2** - Invalid check type or configuration

## Advantages
✅ Single image to build, push, and maintain  
✅ Reduced total image size (shared dependencies)  
✅ Consistent versioning across all checkers  
✅ Simplified CI/CD pipelines  
✅ Easier to extend with new checker types  
✅ Parameter-driven selection (no code changes)  

## Testing Checklist
- [ ] Build JAR successfully
- [ ] Run database checker locally
- [ ] Run EMS checker locally
- [ ] Run search checker locally
- [ ] Build Docker image
- [ ] Test in Kubernetes init container
- [ ] Verify all environment variables work
- [ ] Test base64 password decoding
- [ ] Test retry logic with unreachable service
- [ ] Validate exit codes

## Next Steps
1. Build and test locally
2. Build Docker image
3. Push to container registry
4. Update Helm chart init containers
5. Test in development environment
6. Update documentation
7. Deploy to production

---
**Created**: November 26, 2025  
**Version**: 1.8.0  
**Status**: ✅ Ready for Testing
