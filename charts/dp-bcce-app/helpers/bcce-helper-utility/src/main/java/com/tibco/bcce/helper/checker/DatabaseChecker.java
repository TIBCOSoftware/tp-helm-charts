package com.tibco.bcce.helper.checker;

import java.sql.*;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Properties;
import java.util.Set;

/**
 * Database connection checker for BCCE services
 * 
 * This utility validates database connectivity before starting BCCE application containers.
 * Supports MySQL, Oracle, SQL Server, and PostgreSQL databases.
 * 
 * Exit codes:
 * - 0: Database connection successful
 * - 1: Database connection failed or error occurred
 * 
 * @author TIBCO BCCE Team
 * @version 1.8.0
 */
public class DatabaseChecker {
    
    private static final int DEFAULT_TIMEOUT_SECONDS = 30;
    private static final int DEFAULT_RETRY_COUNT = 3;
    private static final int RETRY_DELAY_MS = 5000;

    /** BCCE-4742: at most this many causes are printed per failed attempt (see describeCauses). */
    private static final int MAX_CAUSE_DEPTH = 10;
    /** BCCE-4742: and each one is cut to this many characters. */
    private static final int MAX_CAUSE_LINE_LENGTH = 300;
    
    public static void main(String[] args) {
        try {
            // Read configuration from environment variables or command-line arguments
            String jdbcUrl = getEnvOrArg("DATABASE_URL", args, 0);
            String username = getEnvOrArg("DATABASE_USERNAME", args, 1);
            String password = getEnvOrArg("DATABASE_PASSWORD", args, 2);
            int timeoutSeconds = getIntEnvOrArg("CONNECTION_TIMEOUT", args, 3, DEFAULT_TIMEOUT_SECONDS);
            int retryCount = getIntEnvOrArg("RETRY_COUNT", args, 4, DEFAULT_RETRY_COUNT);
            
            // Decode base64-encoded password if needed (BCCE stores passwords in base64)
            password = decodeBase64IfNeeded(password);
            
            printHeader();
            System.out.println("Database URL: " + maskPassword(jdbcUrl));
            System.out.println("Username: " + username);
            System.out.println("Connection timeout: " + timeoutSeconds + " seconds");
            System.out.println("Retry count: " + retryCount);
            System.out.println("========================================");
            
            // Detect database type
            DatabaseType dbType = detectDatabaseType(jdbcUrl);
            System.out.println("Detected database type: " + dbType);

            // Explicitly register the JDBC driver for the detected type. The
            // fat JAR no longer bundles any driver, so this Class.forName is the ONLY
            // registration path -- it loads whatever bcce-helper-utility.sh put on the
            // classpath (/app/drivers/ in standalone, the mounted supplement bundle on CP).
            registerDriver(dbType, jdbcUrl);
            System.out.println();
            
            // Attempt connection with retries
            boolean success = false;
            int attempt = 0;
            
            while (attempt < retryCount && !success) {
                attempt++;
                System.out.println("Connection attempt " + attempt + " of " + retryCount + "...");
                
                try {
                    Instant start = Instant.now();
                    success = testConnection(jdbcUrl, username, password, timeoutSeconds, dbType);
                    Duration duration = Duration.between(start, Instant.now());
                    
                    if (success) {
                        System.out.println("✓ Database connection successful!");
                        System.out.println("✓ Connection established in " + duration.toMillis() + "ms");
                    }
                } catch (SQLException e) {
                    System.err.println("✗ Connection attempt " + attempt + " failed");
                    // BCCE-4742: masked like the cause lines below -- a driver may quote a standalone
                    // URL carrying password= in its own message. String.valueOf keeps the old "null".
                    System.err.println("  Error: " + maskPassword(String.valueOf(e.getMessage())));
                    System.err.println("  SQLState: " + e.getSQLState());
                    System.err.println("  Error Code: " + e.getErrorCode());
                    for (String cause : describeCauses(e)) {
                        System.err.println("  Caused by: " + cause);
                    }
                    
                    if (attempt < retryCount) {
                        System.out.println("  Waiting " + (RETRY_DELAY_MS / 1000) + " seconds before retry...");
                        Thread.sleep(RETRY_DELAY_MS);
                        System.out.println();
                    }
                }
            }
            
            System.out.println("========================================");
            
            if (success) {
                System.out.println("Database connectivity check: PASSED");
                System.out.println("Application container can start safely.");
                System.out.println("========================================");
                System.exit(0);
            } else {
                System.err.println("Database connectivity check: FAILED");
                System.err.println("All " + retryCount + " connection attempts failed.");
                System.err.println("========================================");
                System.exit(1);
            }
            
        } catch (DriverNotFoundException e) {
            // MUST stay ABOVE the two handlers below: DriverNotFoundException
            // is a RuntimeException, so placing it after the generic catch makes it dead code
            // and javac will NOT warn. The message is already composed and complete -- printing
            // a stack trace or printUsage()'s 25 lines of env-var documentation here would bury
            // the one thing the operator needs to read.
            System.err.println(e.getMessage());
            System.exit(1);
        } catch (IllegalArgumentException e) {
            System.err.println("ERROR: Configuration error");
            System.err.println(e.getMessage());
            printUsage();
            System.exit(1);
        } catch (Exception e) {
            System.err.println("ERROR: Unexpected error occurred");
            System.err.println("Error message: " + e.getMessage());
            e.printStackTrace();
            System.exit(1);
        }
    }
    
    /**
     * BCCE-4742 -- the cause chain of a failed connection, one line per cause, OUTERMOST FIRST,
     * excluding {@code top} itself (its message is already printed as "Error:").
     *
     * <p>WHY. Drivers wrap the real reason. MySQL Connector/J reports a server certificate the
     * truststore does not trust as "Communications link failure" and keeps the PKIX reason in
     * the cause chain -- MEASURED with 26.10.0 at sslMode=VERIFY_CA against MySQL 8.4 and 8.0.
     * Printing only the top message left a pod in Init:CrashLoopBackOff with nothing pointing
     * at the database CA. Other engines put the reason in the top message already (pgjdbc
     * "SSL error: ... PKIX path building failed", ojdbc "ORA-17002 ... PKIX"), and for them
     * this adds the cause lines underneath without changing what was printed before.
     *
     * <p>Each line is the cause's simple class name and the FIRST line of its message (some
     * drivers' messages run to a dozen lines), passed through {@link #maskPassword} -- a driver can
     * quote the URL in a cause, and a standalone URL may carry {@code password=} -- and then cut
     * to {@value #MAX_CAUSE_LINE_LENGTH} characters. Masking runs BEFORE the cut, so the cut can
     * never leave half a password visible.
     * The walk is BOUNDED ({@value #MAX_CAUSE_DEPTH} causes, then one line saying how many more
     * were omitted) and DE-DUPLICATED by identity, so a cause cycle -- {@code getCause()} is
     * overridable -- cannot loop, and a pathological chain cannot flood the log. Only
     * {@code getCause()} is followed; no stack trace is printed.
     */
    static List<String> describeCauses(Throwable top) {
        List<String> lines = new ArrayList<>();
        Set<Throwable> seen = Collections.newSetFromMap(new IdentityHashMap<>());
        seen.add(top);
        int omitted = 0;
        for (Throwable c = top.getCause(); c != null && seen.add(c); c = c.getCause()) {
            if (lines.size() < MAX_CAUSE_DEPTH) {
                lines.add(describeOne(c));
            } else {
                omitted++;
            }
        }
        if (omitted > 0) {
            lines.add("... " + omitted + " further cause(s) omitted");
        }
        return lines;
    }

    private static String describeOne(Throwable t) {
        String msg = t.getMessage();
        String first = msg == null ? "" : maskPassword(msg.trim().split("\\R", 2)[0].trim());
        String line = first.isEmpty() ? t.getClass().getSimpleName()
                                       : t.getClass().getSimpleName() + ": " + first;
        return line.length() <= MAX_CAUSE_LINE_LENGTH ? line
                : line.substring(0, MAX_CAUSE_LINE_LENGTH) + "...";
    }

    /**
     * Test database connection
     */
    private static boolean testConnection(String jdbcUrl, String username, String password,
                                         int timeoutSeconds, DatabaseType dbType) throws SQLException {
        Properties props = new Properties();
        props.setProperty("user", username);
        props.setProperty("password", password);
        
        // Add database-specific connection properties.
        //
        // BCCE-5896 follow-up -- THESE MAY SET TIMEOUTS AND NOTHING THAT CHANGES THE TLS
        // POSTURE. Properties passed to DriverManager.getConnection OVERRIDE the same
        // settings in the JDBC URL, so anything TLS-related here silently replaces what
        // the chart rendered -- and this probe then reports success for a connection the
        // application cannot actually make.
        //
        // That is not hypothetical, it is what was happening. This switch used to force
        // `useSSL=false` for MySQL and `encrypt=false` + `trustServerCertificate=true`
        // for SQL Server. Measured 2026-09-21: the rendered bare SQL Server URL FAILS from
        // the application (mssql-jdbc 12.6.1 defaults encrypt=true) while this checker
        // reported it GREEN -- a false-positive gate in front of a pod that then could not
        // reach its database.
        //
        // If a connection needs TLS settings, they belong in the URL, where the application
        // will see them too. Do not reintroduce TLS properties here.
        switch (dbType) {
            case MYSQL:
                // allowPublicKeyRetrieval is an AUTH concern, not a TLS one: caching_sha2
                // password auth needs it when the channel is not encrypted. It does not
                // change whether TLS is used, so it stays.
                props.setProperty("allowPublicKeyRetrieval", "true");
                props.setProperty("connectTimeout", String.valueOf(timeoutSeconds * 1000));
                props.setProperty("socketTimeout", String.valueOf(timeoutSeconds * 1000));
                break;

            case ORACLE:
                props.setProperty("oracle.jdbc.timezoneAsRegion", "false");
                props.setProperty("oracle.net.CONNECT_TIMEOUT", String.valueOf(timeoutSeconds * 1000));
                props.setProperty("oracle.jdbc.ReadTimeout", String.valueOf(timeoutSeconds * 1000));
                break;

            case SQLSERVER:
                props.setProperty("loginTimeout", String.valueOf(timeoutSeconds));
                break;

            case POSTGRES:
                // PostgreSQL JDBC timeouts are expressed in SECONDS (unlike MySQL's ms).
                props.setProperty("connectTimeout", String.valueOf(timeoutSeconds));
                props.setProperty("socketTimeout", String.valueOf(timeoutSeconds));
                props.setProperty("loginTimeout", String.valueOf(timeoutSeconds));
                break;
        }
        
        // Set DriverManager login timeout as fallback
        DriverManager.setLoginTimeout(timeoutSeconds);
        
        try (Connection conn = DriverManager.getConnection(jdbcUrl, props)) {
            System.out.println("  ✓ Connection established");
            
            // Verify connection is valid
            if (conn.isValid(timeoutSeconds)) {
                System.out.println("  ✓ Connection validated");
                
                // Get database metadata
                DatabaseMetaData metaData = conn.getMetaData();
                System.out.println("  ✓ Database: " + metaData.getDatabaseProductName() + 
                                 " " + metaData.getDatabaseProductVersion());
                System.out.println("  ✓ Driver: " + metaData.getDriverName() + 
                                 " " + metaData.getDriverVersion());
                
                // Check if a specific table needs to be validated
                String tableToCheck = System.getenv("CHECK_TABLE");
                if (tableToCheck != null && !tableToCheck.isEmpty()) {
                    // Resolve the schema/owner to look the table up in (database-specific)
                    String schema = resolveSchema(jdbcUrl, username, dbType);
                    System.out.println("  Checking for table: " + tableToCheck + " in schema: " + schema);
                    return checkTableExists(conn, tableToCheck, schema, dbType);
                }
                
                // Execute simple query to verify database is operational
                try (Statement stmt = conn.createStatement()) {
                    String testQuery = getTestQuery(dbType);
                    System.out.println("  ✓ Executing test query: " + testQuery);
                    
                    try (ResultSet rs = stmt.executeQuery(testQuery)) {
                        if (rs.next()) {
                            System.out.println("  ✓ Test query successful");
                            return true;
                        }
                    }
                }
            } else {
                System.err.println("  ✗ Connection validation failed");
                return false;
            }
        }
        
        return false;
    }
    
    /**
     * Check if a specific table exists in the database schema
     */
    private static boolean checkTableExists(Connection conn, String tableName, String schema,
                                           DatabaseType dbType) throws SQLException {
        System.out.println("  Querying INFORMATION_SCHEMA for table: " + tableName);
        
        try (Statement stmt = conn.createStatement()) {
            String query = getTableExistsQuery(tableName, schema, dbType);
            System.out.println("  Executing query: " + query);
            
            try (ResultSet rs = stmt.executeQuery(query)) {
                if (rs.next()) {
                    int count = rs.getInt(1);
                    if (count > 0) {
                        System.out.println("  ✓ Table " + tableName + " exists in database");
                        return true;
                    } else {
                        System.err.println("  ✗ Table " + tableName + " does NOT exist in database");
                        return false;
                    }
                }
            }
        } catch (SQLException e) {
            System.err.println("  ✗ Error querying for table existence: " + e.getMessage());
            System.err.println("  SQLState: " + e.getSQLState());
            System.err.println("  Error Code: " + e.getErrorCode());
            
            // Try alternative query if first one fails (case sensitivity or schema differences)
            System.out.println("  Attempting case-insensitive search...");
            try (Statement stmt = conn.createStatement()) {
                String caseInsensitiveQuery = getTableExistsCaseInsensitiveQuery(tableName, schema, dbType);
                System.out.println("  Executing query: " + caseInsensitiveQuery);
                
                try (ResultSet rs = stmt.executeQuery(caseInsensitiveQuery)) {
                    if (rs.next()) {
                        int count = rs.getInt(1);
                        if (count > 0) {
                            System.out.println("  ✓ Table (case-insensitive) " + tableName + " exists in database");
                            return true;
                        }
                    }
                }
            } catch (SQLException e2) {
                System.err.println("  ✗ Case-insensitive search also failed: " + e2.getMessage());
                return false;
            }
        }
        
        return false;
    }
    
    /**
     * Get database-specific query to check table existence in the specified schema
     */
    private static String getTableExistsQuery(String tableName, String schema, DatabaseType dbType) {
        switch (dbType) {
            case MYSQL:
                // Check in the specified database
                return "SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES " +
                       "WHERE TABLE_SCHEMA = '" + escapeString(schema) + "' AND TABLE_NAME = '" + escapeString(tableName) + "'";
            
            case ORACLE:
                // Oracle stores table names in uppercase
                return "SELECT COUNT(*) FROM ALL_TABLES " +
                       "WHERE OWNER = '" + schema.toUpperCase() + "' AND TABLE_NAME = '" + tableName.toUpperCase() + "'";
            
            case SQLSERVER:
                // SQL Server checks all dbo schemas by default, but can be specified
                return "SELECT COUNT(*) FROM " + schema + ".INFORMATION_SCHEMA.TABLES " +
                       "WHERE TABLE_NAME = '" + escapeString(tableName) + "'";

            case POSTGRES:
                // PostgreSQL folds unquoted identifiers to lower case and exposes the
                // database name as information_schema.tables.table_catalog (table_schema
                // is the namespace, e.g. public). Match case-insensitively on the table
                // name within the connected database (catalog).
                return "SELECT COUNT(*) FROM information_schema.tables " +
                       "WHERE table_catalog = '" + escapeString(schema) + "' AND LOWER(table_name) = LOWER('" + escapeString(tableName) + "')";

            default:
                return "SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = '" + tableName + "'";
        }
    }

    /**
     * Get case-insensitive table existence query as fallback
     */
    private static String getTableExistsCaseInsensitiveQuery(String tableName, String schema, DatabaseType dbType) {
        switch (dbType) {
            case MYSQL:
                return "SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES " +
                       "WHERE TABLE_SCHEMA = '" + escapeString(schema) + "' AND LOWER(TABLE_NAME) = LOWER('" + escapeString(tableName) + "')";
            
            case ORACLE:
                return "SELECT COUNT(*) FROM ALL_TABLES " +
                       "WHERE OWNER = '" + schema.toUpperCase() + "' AND UPPER(TABLE_NAME) = '" + tableName.toUpperCase() + "'";
            
            case SQLSERVER:
                return "SELECT COUNT(*) FROM " + schema + ".INFORMATION_SCHEMA.TABLES " +
                       "WHERE LOWER(TABLE_NAME) = LOWER('" + escapeString(tableName) + "')";

            case POSTGRES:
                return "SELECT COUNT(*) FROM information_schema.tables " +
                       "WHERE table_catalog = '" + escapeString(schema) + "' AND LOWER(table_name) = LOWER('" + escapeString(tableName) + "')";

            default:
                return "SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES WHERE LOWER(TABLE_NAME) = LOWER('" + tableName + "')";
        }
    }
    
    /**
     * Simple SQL string escaping to prevent injection issues
     */
    private static String escapeString(String str) {
        if (str == null) return "";
        return str.replace("'", "''");
    }
    
    /**
     * Resolve the schema/owner used for the table-existence check.
     *
     * The notion of "schema" is database-specific:
     *  - MySQL:      the database name from the JDBC URL (INFORMATION_SCHEMA.TABLE_SCHEMA).
     *  - SQL Server: the database (catalog) name from the JDBC URL.
     *  - Oracle:     the object OWNER, which is the schema of the connecting user, NOT the
     *                SID/service name in the URL. Using the SID/service (as the URL parser
     *                returns) makes ALL_TABLES.OWNER never match, so the schema check always
     *                fails on Oracle. Derive it from the connection username instead.
     *  - PostgreSQL: the database name from the JDBC URL, matched against
     *                information_schema.tables.table_catalog.
     */
    private static String resolveSchema(String jdbcUrl, String username, DatabaseType dbType) {
        if (dbType == DatabaseType.ORACLE) {
            if (username == null || username.trim().isEmpty()) {
                throw new IllegalArgumentException(
                    "Oracle schema check requires a database username to resolve the table OWNER");
            }
            return username.trim();
        }
        return extractSchemaFromUrl(jdbcUrl, dbType);
    }

    /**
     * Extract schema/database name from JDBC URL
     */
    private static String extractSchemaFromUrl(String jdbcUrl, DatabaseType dbType) {
        try {
            switch (dbType) {
                case MYSQL:
                    // jdbc:mysql://host:port/database[?parameters]
                    int startIdx = jdbcUrl.lastIndexOf("/") + 1;
                    int endIdx = jdbcUrl.indexOf("?", startIdx);
                    if (endIdx == -1) {
                        endIdx = jdbcUrl.length();
                    }
                    String database = jdbcUrl.substring(startIdx, endIdx).trim();
                    if (database.isEmpty()) {
                        throw new IllegalArgumentException("No database name found in MySQL JDBC URL: " + jdbcUrl);
                    }
                    return database;
                    
                case ORACLE:
                    // jdbc:oracle:thin:@host:port:SID or @//host:port/SERVICE_NAME
                    // Extract the last component as the database/SID
                    String oracleUrl = jdbcUrl.substring(jdbcUrl.lastIndexOf("@") + 1);
                    if (oracleUrl.contains(":")) {
                        // SID format: host:port:SID
                        String[] parts = oracleUrl.split(":");
                        return parts[parts.length - 1];
                    } else if (oracleUrl.contains("/")) {
                        // Service name format: //host:port/SERVICE_NAME
                        return oracleUrl.substring(oracleUrl.lastIndexOf("/") + 1);
                    }
                    return oracleUrl;
                    
                case SQLSERVER:
                    // jdbc:sqlserver://host:port;databaseName=database or ;database=database
                    if (jdbcUrl.contains("databaseName=")) {
                        String[] parts = jdbcUrl.split("databaseName=");
                        String dbName = parts[1].split("[;]")[0].trim();
                        if (!dbName.isEmpty()) {
                            return dbName;
                        }
                    }
                    if (jdbcUrl.contains(";database=")) {
                        String[] parts = jdbcUrl.split(";database=");
                        String dbName = parts[1].split("[;]")[0].trim();
                        if (!dbName.isEmpty()) {
                            return dbName;
                        }
                    }
                    throw new IllegalArgumentException("No database name found in SQL Server JDBC URL: " + jdbcUrl);

                case POSTGRES:
                    // jdbc:postgresql://host:port/database[?parameters]
                    int pgStart = jdbcUrl.lastIndexOf("/") + 1;
                    int pgEnd = jdbcUrl.indexOf("?", pgStart);
                    if (pgEnd == -1) {
                        pgEnd = jdbcUrl.length();
                    }
                    String pgDatabase = jdbcUrl.substring(pgStart, pgEnd).trim();
                    if (pgDatabase.isEmpty()) {
                        throw new IllegalArgumentException("No database name found in PostgreSQL JDBC URL: " + jdbcUrl);
                    }
                    return pgDatabase;

                default:
                    throw new IllegalArgumentException("Unknown database type: " + dbType);
            }
        } catch (Exception e) {
            throw new IllegalArgumentException("Failed to extract schema/database from JDBC URL: " + jdbcUrl + 
                " (" + e.getMessage() + ")");
        }
    }
    
    /**
     * Get database-specific test query
     */
    private static String getTestQuery(DatabaseType dbType) {
        switch (dbType) {
            case MYSQL:
            case SQLSERVER:
            case POSTGRES:
                return "SELECT 1";
            case ORACLE:
                return "SELECT 1 FROM DUAL";
            default:
                return "SELECT 1";
        }
    }
    
    /**
     * Detect database type from JDBC URL
     */
    private static DatabaseType detectDatabaseType(String jdbcUrl) {
        String url = jdbcUrl.toLowerCase();
        if (url.startsWith("jdbc:mysql:")) {
            return DatabaseType.MYSQL;
        } else if (url.startsWith("jdbc:oracle:")) {
            return DatabaseType.ORACLE;
        } else if (url.startsWith("jdbc:sqlserver:")) {
            return DatabaseType.SQLSERVER;
        } else if (url.startsWith("jdbc:postgresql:")) {
            return DatabaseType.POSTGRES;
        } else {
            throw new IllegalArgumentException("Unsupported database type in JDBC URL: " + jdbcUrl +
                "\nSupported types: MySQL, Oracle, SQL Server, PostgreSQL");
        }
    }
    
    /**
     * Explicitly load and register the JDBC driver for the detected database type.
     *
     * This image ships NO third-party JDBC driver, exactly as the bcce-is /
     * bcce-ps / bcce-cms service images do not. The driver arrives on the classpath that
     * bcce-helper-utility.sh assembles -- /app/drivers/ in standalone (staged from
     * download_dir at image-build time) or the mounted global.supplements[] bundle on CP --
     * so this Class.forName is the only thing that registers it with DriverManager.
     *
     * A missing driver throws {@link DriverNotFoundException}, NOT the previous
     * IllegalStateException-with-a-cause: AC 5 requires the operator to read what was
     * searched and what to do about it, not a ClassNotFoundException stack trace.
     */
    private static void registerDriver(DatabaseType dbType, String jdbcUrl) {
        String driverClass = getDriverClassName(dbType);
        try {
            Class.forName(driverClass);
            System.out.println("Loaded JDBC driver: " + driverClass);
        } catch (ClassNotFoundException e) {
            throw new DriverNotFoundException(driverNotFoundMessage(dbType, driverClass, jdbcUrl));
        }
    }

    /**
     * Raised when no JDBC driver for the detected database type is on the
     * classpath. Carries a complete, already-composed operator message and deliberately NO
     * cause -- a cause is a chain something downstream can print, and the stack trace is the
     * signal AC 5 exists to replace.
     */
    static class DriverNotFoundException extends RuntimeException {
        private static final long serialVersionUID = 1L;

        DriverNotFoundException(String message) {
            super(message);
        }
    }

    /**
     * Compose the AC-5 diagnostic. Every field has exactly one source of truth:
     * BCCE_DRIVER_SEARCH and BCCE_DRIVER_CP are exported by bcce-helper-utility.sh, which is
     * the only thing that knows where it looked; BCCE_INSTALL_MODE is rendered by the chart
     * from bcceCommon.installMode; the effective classpath comes from the JVM itself.
     *
     * The ABSENCE of BCCE_DRIVER_SEARCH is itself diagnostic: it means this JVM was not
     * started by the wrapper, i.e. by a `java -jar` call site, which ignores -cp entirely.
     */
    private static String driverNotFoundMessage(DatabaseType dbType, String driverClass, String jdbcUrl) {
        String searched = System.getenv("BCCE_DRIVER_SEARCH");
        String found = System.getenv("BCCE_DRIVER_CP");
        String installMode = System.getenv("BCCE_INSTALL_MODE");

        StringBuilder sb = new StringBuilder();
        sb.append(System.lineSeparator());
        sb.append("========================================").append(System.lineSeparator());
        sb.append("NO JDBC DRIVER ON THE CLASSPATH").append(System.lineSeparator());
        sb.append("========================================").append(System.lineSeparator());
        sb.append("database type detected : ").append(dbType)
          .append("          (from DATABASE_URL ").append(maskPassword(jdbcUrl)).append(")")
          .append(System.lineSeparator());
        sb.append("driver class required  : ").append(driverClass).append(System.lineSeparator());
        sb.append("install mode           : ")
          .append(isBlank(installMode) ? "(not set -- both remedies shown below)" : installMode)
          .append(System.lineSeparator());
        sb.append("directories searched   :").append(System.lineSeparator());
        if (isBlank(searched)) {
            sb.append("  (none -- BCCE_DRIVER_SEARCH is unset)").append(System.lineSeparator());
        } else {
            for (String line : searched.split("\\R")) {
                sb.append("  ").append(line).append(System.lineSeparator());
            }
        }
        sb.append("jars placed on the classpath : ");
        if (isBlank(found)) {
            sb.append("(none)").append(System.lineSeparator());
        } else {
            sb.append(System.lineSeparator());
            for (String line : found.split("\\R")) {
                sb.append("  ").append(line).append(System.lineSeparator());
            }
        }
        sb.append("effective -cp          : ").append(System.getProperty("java.class.path"))
          .append(System.lineSeparator());
        sb.append(System.lineSeparator());
        sb.append("This image deliberately ships WITHOUT third-party JDBC drivers, the same way")
          .append(System.lineSeparator());
        sb.append("bcce-is / bcce-ps / bcce-cms do. The driver must arrive from the install mode's own channel:")
          .append(System.lineSeparator());
        sb.append(System.lineSeparator());
        sb.append("  cp         : add a JDBC driver to this instance's supplements in the provisioning wizard,")
          .append(System.lineSeparator());
        sb.append("               then Update the instance. The probe reads the SAME supplement bundle the")
          .append(System.lineSeparator());
        sb.append("               service containers do, so one upload covers both.")
          .append(System.lineSeparator());
        sb.append("  standalone : download the driver named in build/config/configuration.properties into")
          .append(System.lineSeparator());
        sb.append("               download_dir and REBUILD the helper image: helpers/build-push-helper.sh,")
          .append(System.lineSeparator());
        sb.append("               or helpers/build-push-helper.ps1 on Windows.")
          .append(System.lineSeparator());

        if (isBlank(searched)) {
            sb.append(System.lineSeparator());
            sb.append("NOTE: this process was launched with 'java -jar', which IGNORES -cp. The driver classpath is")
              .append(System.lineSeparator());
            sb.append("  assembled by /app/bcce-helper-utility.sh; launch via that instead.")
              .append(System.lineSeparator());
        }
        return sb.toString();
    }

    private static boolean isBlank(String s) {
        return s == null || s.trim().isEmpty();
    }

    /**
     * Get the JDBC driver class name for the given database type
     */
    private static String getDriverClassName(DatabaseType dbType) {
        switch (dbType) {
            case MYSQL:
                return "com.mysql.cj.jdbc.Driver";
            case ORACLE:
                return "oracle.jdbc.OracleDriver";
            case SQLSERVER:
                return "com.microsoft.sqlserver.jdbc.SQLServerDriver";
            case POSTGRES:
                return "org.postgresql.Driver";
            default:
                throw new IllegalArgumentException("No JDBC driver mapping for database type: " + dbType);
        }
    }

    /**
     * Get environment variable or command-line argument
     */
    private static String getEnvOrArg(String envName, String[] args, int argIndex) {
        // Try environment variable first
        String value = System.getenv(envName);
        if (value != null && !value.isEmpty()) {
            return value;
        }
        
        // Try command line argument
        if (args.length > argIndex) {
            return args[argIndex];
        }
        
        throw new IllegalArgumentException("Missing required parameter: " + envName +
            "\nProvide via environment variable or command-line argument");
    }
    
    /**
     * Get integer environment variable or command-line argument with default
     */
    private static int getIntEnvOrArg(String envName, String[] args, int argIndex, int defaultValue) {
        try {
            String value = System.getenv(envName);
            if (value != null && !value.isEmpty()) {
                return Integer.parseInt(value);
            }
            
            if (args.length > argIndex) {
                return Integer.parseInt(args[argIndex]);
            }
        } catch (NumberFormatException e) {
            System.err.println("WARNING: Invalid integer value for " + envName + ", using default: " + defaultValue);
        }
        
        return defaultValue;
    }
    
    /**
     * Mask password in JDBC URL for logging
     */
    private static String maskPassword(String jdbcUrl) {
        if (jdbcUrl.contains("password=")) {
            return jdbcUrl.replaceAll("password=[^;&]*", "password=****");
        }
        return jdbcUrl;
    }
    
    /**
     * Decode base64-encoded password if it appears to be base64
     * BCCE stores passwords in base64 format in values.yaml
     */
    private static String decodeBase64IfNeeded(String password) {
        if (password == null || password.isEmpty()) {
            return password;
        }
        
        try {
            // Check if the string looks like base64
            if (password.matches("^[A-Za-z0-9+/]*={0,2}$") && password.length() % 4 == 0) {
                byte[] decodedBytes = java.util.Base64.getDecoder().decode(password);
                String decoded = new String(decodedBytes, java.nio.charset.StandardCharsets.UTF_8);
                
                // Verify the decoded string is valid (printable characters)
                if (decoded.matches("^[\\x20-\\x7E]+$")) {
                    System.out.println("✓ Decoded base64-encoded password");
                    return decoded;
                }
            }
        } catch (IllegalArgumentException e) {
            // Not valid base64, use as-is
        }
        
        return password;
    }
    
    /**
     * Print application header
     */
    private static void printHeader() {
        System.out.println("========================================");
        System.out.println("BCCE Database Connection Checker");
        System.out.println("Version: 1.8.0");
        System.out.println("========================================");
    }
    
    /**
     * Print usage information
     */
    private static void printUsage() {
        System.out.println();
        System.out.println("Usage:");
        System.out.println("  Environment Variables:");
        System.out.println("    DATABASE_URL       - JDBC connection URL (required)");
        System.out.println("    DATABASE_USERNAME  - Database username (required)");
        System.out.println("    DATABASE_PASSWORD  - Database password (required)");
        System.out.println("    CONNECTION_TIMEOUT - Connection timeout in seconds (default: 30)");
        System.out.println("    RETRY_COUNT        - Number of retry attempts (default: 3)");
        System.out.println();
        System.out.println("  Command-line Arguments:");
        System.out.println("    1. DATABASE_URL");
        System.out.println("    2. DATABASE_USERNAME");
        System.out.println("    3. DATABASE_PASSWORD");
        System.out.println("    4. CONNECTION_TIMEOUT (optional)");
        System.out.println("    5. RETRY_COUNT (optional)");
        System.out.println();
        System.out.println("Examples:");
        System.out.println("  MySQL:");
        System.out.println("    DATABASE_URL=jdbc:mysql://localhost:3306/bcce");
        System.out.println("  Oracle:");
        System.out.println("    DATABASE_URL=jdbc:oracle:thin:@localhost:1521:ORCL");
        System.out.println("  SQL Server:");
        System.out.println("    DATABASE_URL=jdbc:sqlserver://localhost:1433;databaseName=bcce");
        System.out.println("  PostgreSQL:");
        System.out.println("    DATABASE_URL=jdbc:postgresql://localhost:5432/bcce");
    }
    
    /**
     * Supported database types
     */
    enum DatabaseType {
        MYSQL, ORACLE, SQLSERVER, POSTGRES
    }
}
