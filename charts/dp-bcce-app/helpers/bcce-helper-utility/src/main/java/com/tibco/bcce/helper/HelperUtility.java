package com.tibco.bcce.helper;

import com.tibco.bcce.helper.checker.DatabaseChecker;
import com.tibco.bcce.helper.checker.PortChecker;
import com.tibco.bcce.helper.checker.SearchChecker;
import com.tibco.bcce.helper.checker.StorageChecker;
import com.tibco.bcce.helper.checker.UrlChecker;

/**
 * BCCE Helper Utility - Unified connectivity and preflight checker for BCCE services
 *
 * This utility consolidates database, search engine, URL, TCP port and storage preflight
 * checks into a single container image, with check type selection via environment variable
 * or command-line parameter.
 *
 * Usage:
 *   java -jar bcce-helper-utility.jar <check-type> [args...]
 *
 * Check Types:
 *   - database (or db): Database connectivity check (MySQL, Oracle, SQL Server, PostgreSQL)
 *   - search (or es): Search engine check (Elasticsearch/OpenSearch)
 *   - checkurl (or url): HTTP endpoint availability check
 *   - checkport (or port): TCP port connectivity check
 *   - storage: Storage preflight - mounted, a directory, and provably writable by the
 *     effective uid (BCCE-6027 / S-3, S-4)
 *
 * Environment Variable:
 *   - CHECK_TYPE: Specify the check type (database|search|checkurl|checkport|storage)
 * 
 * Exit codes:
 *   - 0: Check successful
 *   - 1: Check failed or error occurred
 *   - 2: Invalid check type or configuration
 * 
 * @author TIBCO BCCE Team
 * @version 1.8.0
 */
public class HelperUtility {
    
    private static final String VERSION = "1.8.0";
    
    public static void main(String[] args) {
        try {
            // Determine check type from environment variable or first argument
            String checkType = System.getenv("CHECK_TYPE");
            
            if (checkType == null || checkType.trim().isEmpty()) {
                if (args.length > 0) {
                    checkType = args[0];
                    // Remove first arg and pass rest to checker
                    String[] checkerArgs = new String[args.length - 1];
                    System.arraycopy(args, 1, checkerArgs, 0, args.length - 1);
                    args = checkerArgs;
                } else {
                    printUsage();
                    System.exit(2);
                    return;
                }
            }
            
            checkType = checkType.trim().toLowerCase();
            
            // Route to appropriate checker
            switch (checkType) {
                case "database":
                case "db":
                    System.out.println("BCCE Helper Utility v" + VERSION + " - Database Checker");
                    System.out.println();
                    DatabaseChecker.main(args);
                    break;
                    
                case "search":
                case "es":
                case "elasticsearch":
                case "opensearch":
                    System.out.println("BCCE Helper Utility v" + VERSION + " - Search Checker");
                    System.out.println();
                    SearchChecker.main(args);
                    break;
                    
                case "checkurl":
                case "url":
                    System.out.println("BCCE Helper Utility v" + VERSION + " - URL Checker");
                    System.out.println();
                    UrlChecker.main(args);
                    break;
                    
                case "checkport":
                case "port":
                    System.out.println("BCCE Helper Utility v" + VERSION + " - Port Checker");
                    System.out.println();
                    PortChecker.main(args);
                    break;

                case "storage":
                    System.out.println("BCCE Helper Utility v" + VERSION + " - Storage Checker");
                    System.out.println();
                    StorageChecker.main(args);
                    break;

                default:
                    System.err.println("ERROR: Invalid check type: " + checkType);
                    System.err.println();
                    printUsage();
                    System.exit(2);
            }
            
        } catch (Exception e) {
            System.err.println("ERROR: Unexpected error in helper utility");
            System.err.println("Error message: " + e.getMessage());
            e.printStackTrace();
            System.exit(1);
        }
    }
    
    private static void printUsage() {
        System.out.println("========================================");
        System.out.println("BCCE Helper Utility v" + VERSION);
        System.out.println("========================================");
        System.out.println();
        System.out.println("Usage:");
        System.out.println("  java -jar bcce-helper-utility.jar <check-type> [args...]");
        System.out.println();
        System.out.println("Check Types:");
        System.out.println("  database, db       - Database connectivity check");
        System.out.println("  search, es         - Search engine check (Elasticsearch/OpenSearch)");
        System.out.println("  checkurl, url      - HTTP endpoint availability check");
        System.out.println("  checkport, port    - TCP port connectivity check");
        System.out.println("  storage            - Storage preflight (mounted, a directory, provably writable)");
        System.out.println();
        System.out.println("Environment Variables:");
        System.out.println("  CHECK_TYPE         - Specify the check type (database|search|checkurl|checkport|storage)");
        System.out.println();
        System.out.println("Examples:");
        System.out.println("  # Database check");
        System.out.println("  java -jar bcce-helper-utility.jar database");
        System.out.println("  CHECK_TYPE=database java -jar bcce-helper-utility.jar");
        System.out.println();
        System.out.println("  # Search engine check");
        System.out.println("  java -jar bcce-helper-utility.jar search");
        System.out.println();
        System.out.println("  # URL check");
        System.out.println("  CHECK_TYPE=checkurl URL=http://localhost:8080/ java -jar bcce-helper-utility.jar");
        System.out.println();
        System.out.println("  # Port check");
        System.out.println("  CHECK_TYPE=checkport HOST=localhost PORT=8080 java -jar bcce-helper-utility.jar");
        System.out.println();
        System.out.println("  # Storage preflight");
        System.out.println("  CHECK_TYPE=storage STORAGE_MODE=hostPath PATHS=/mnt/bcce/data \\");
        System.out.println("    java -jar bcce-helper-utility.jar");
        System.out.println();
        System.out.println("For detailed configuration of each checker, set CHECK_TYPE and run with no args");
        System.out.println("or see the individual checker documentation.");
        System.out.println("========================================");
    }
}
