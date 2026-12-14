# CheckPort Feature Addition

## Overview
Added TCP port connectivity check functionality to the BCCE Helper Utility to support SSL-enabled services that use self-signed certificates. This allows init containers to verify service availability without encountering SSL certificate validation errors.

## Files Modified

### 1. HelperUtility.java
**Path:** `src/main/java/com/tibco/bcce/helper/HelperUtility.java`

**Changes:**
- Added import for `PortChecker` class
- Added "checkport" and "port" aliases to switch statement
- Updated documentation to include checkport check type
- Added example usage in printUsage() method

### 2. PortChecker.java (NEW)
**Path:** `src/main/java/com/tibco/bcce/helper/checker/PortChecker.java`

**Description:** New checker class for TCP port connectivity validation

**Features:**
- TCP socket connection test (no SSL certificate validation)
- Configurable retry logic with timeout
- Environment variable configuration
- Result file output support

**Environment Variables:**
- `HOST` (required): Target host to check
- `PORT` (required): Target port to check (1-65535)
- `RETRY_INTERVAL` (optional): Seconds between retries (default: 5)
- `TIMEOUT` (optional): Total timeout in seconds (default: 300)
- `RESULT_FILE` (optional): File path to write result (OK/FAIL)

**Exit Codes:**
- 0: Port check successful
- 1: Port check failed or error occurred

## Usage

### Command Line
```bash
# Using command argument
java -jar bcce-helper-utility.jar checkport

# Using environment variable
CHECK_TYPE=checkport HOST=localhost PORT=8080 java -jar bcce-helper-utility.jar
```

### In Kubernetes Init Container
```yaml
- name: wait-for-service
  image: bcce-helper-utility:1.8.0
  command: ['java', '-jar', '/app/bcce-helper-utility.jar']
  env:
    - name: CHECK_TYPE
      value: "checkport"
    - name: HOST
      value: "my-service"
    - name: PORT
      value: "8080"
    - name: RETRY_INTERVAL
      value: "5"
    - name: TIMEOUT
      value: "300"
```

## Use Cases

### SSL-Enabled Services with Self-Signed Certificates
When a service uses HTTPS with self-signed certificates, URL-based health checks will fail with certificate validation errors. The checkport functionality bypasses this by checking only if the port is accepting TCP connections.

**Example:** service with SSL enabled and self-signed certificate
```yaml
# Before (fails with SSL cert errors)
env:
  - name: CHECK_TYPE
    value: "checkurl"
  - name: URL
    value: "https://my-service:7070/health"
  - name: EXPECTED_STATUS
    value: "200"

# After (works with self-signed certs)
env:
  - name: CHECK_TYPE
    value: "checkport"
  - name: HOST
    value: "my-service"
  - name: PORT
    value: "7070"
```

## Build Instructions

1. Build the JAR:
   ```powershell
   cd bccehelm/bcce/helpers/bcce-helper-utility
   .\build.ps1
   ```

2. Build the Docker image:
   ```powershell
   docker build -t bcce-helper-utility:1.8.0 .
   ```

3. Push to registry (if needed):
   ```powershell
   docker tag bcce-helper-utility:1.8.0 <registry>/bcce-helper-utility:1.8.0
   docker push <registry>/bcce-helper-utility:1.8.0
   ```

## Testing

### Test Successful Connection
```powershell
# Start a test server on port 8080
# In another terminal:
CHECK_TYPE=checkport HOST=localhost PORT=8080 java -jar build\libs\bcce-helper-utility-1.8.0-all.jar
```

### Test Failed Connection
```powershell
CHECK_TYPE=checkport HOST=localhost PORT=9999 TIMEOUT=30 java -jar build\libs\bcce-helper-utility-1.8.0-all.jar
```

## Integration with Helm Charts

The checkport functionality is used in init containers that need to verify SSL-enabled services without certificate validation. Example:

### Example Helm Values
```yaml
bcce-as:
  initContainers:
    waitForCms:
      enabled: true
      sslEnabled: false  # Uses checkurl; set true to use checkport for SSL services
      port: 6070
      timeout: 300
      retryInterval: 5
```

## Technical Details

### Connection Test Implementation
The PortChecker uses Java's `Socket` class with a timeout:

```java
Socket socket = new Socket();
socket.connect(new InetSocketAddress(host, port), CONNECTION_TIMEOUT_MS);
```

This approach:
- Tests TCP connectivity only
- Does not perform SSL handshake
- Does not validate certificates
- Returns immediately on successful connection
- Times out after 10 seconds per attempt
- Retries with configurable interval until total timeout

### Comparison with URL Checker

| Feature | checkurl | checkport |
|---------|----------|-----------|
| Protocol | HTTP/HTTPS | TCP |
| SSL Validation | Yes | No |
| Certificate Check | Yes | No |
| Response Validation | HTTP status code | Connection only |
| Best For | HTTP services | SSL services with self-signed certs |

## Version History

- **v1.0.0** (2025-12-25): Initial checkport feature implementation
  - Added PortChecker class
  - Updated HelperUtility to support checkport routing
  - Updated documentation and usage examples
