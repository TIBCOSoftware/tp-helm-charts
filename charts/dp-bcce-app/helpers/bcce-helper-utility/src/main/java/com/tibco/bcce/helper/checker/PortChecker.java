package com.tibco.bcce.helper.checker;

import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.time.Duration;
import java.time.Instant;

/**
 * TCP Port checker for BCCE init containers
 * 
 * This utility validates TCP port connectivity before starting BCCE application containers.
 * Useful for checking services that use SSL/TLS with self-signed certificates where
 * URL checks would fail due to certificate validation issues.
 * 
 * Environment Variables:
 * - HOST (required): Target host to check
 * - PORT (required): Target port to check
 * - RETRY_INTERVAL (optional): Interval between retries in seconds (default: 5)
 * - TIMEOUT (optional): Total timeout in seconds (default: 300)
 * - RESULT_FILE (optional): File path to write result (OK/FAIL)
 * 
 * Exit codes:
 * - 0: Port check successful
 * - 1: Port check failed or error occurred
 * 
 * @author TIBCO BCCE Team
 * @version 1.8.0
 */
public class PortChecker {
    
    private static final int DEFAULT_TIMEOUT_SECONDS = 300;
    private static final int DEFAULT_RETRY_INTERVAL_SECONDS = 5;
    private static final int CONNECTION_TIMEOUT_MS = 10000; // 10 seconds per connection attempt
    
    public static void main(String[] args) {
        try {
            // Read configuration from environment variables
            String host = System.getenv("HOST");
            String portStr = System.getenv("PORT");
            String retryIntervalStr = System.getenv("RETRY_INTERVAL");
            String timeoutStr = System.getenv("TIMEOUT");
            String resultFile = System.getenv("RESULT_FILE");
            
            if (host == null || host.trim().isEmpty()) {
                System.err.println("ERROR: HOST environment variable is required");
                writeResult(resultFile, "FAIL");
                System.exit(1);
                return;
            }
            
            if (portStr == null || portStr.trim().isEmpty()) {
                System.err.println("ERROR: PORT environment variable is required");
                writeResult(resultFile, "FAIL");
                System.exit(1);
                return;
            }
            
            int port;
            try {
                port = Integer.parseInt(portStr.trim());
                if (port < 1 || port > 65535) {
                    System.err.println("ERROR: PORT must be between 1 and 65535");
                    writeResult(resultFile, "FAIL");
                    System.exit(1);
                    return;
                }
            } catch (NumberFormatException e) {
                System.err.println("ERROR: Invalid PORT value: " + portStr);
                writeResult(resultFile, "FAIL");
                System.exit(1);
                return;
            }
            
            int retryInterval = DEFAULT_RETRY_INTERVAL_SECONDS;
            if (retryIntervalStr != null && !retryIntervalStr.trim().isEmpty()) {
                try {
                    retryInterval = Integer.parseInt(retryIntervalStr.trim());
                } catch (NumberFormatException e) {
                    System.err.println("WARNING: Invalid RETRY_INTERVAL, using default: " + DEFAULT_RETRY_INTERVAL_SECONDS);
                }
            }
            
            int totalTimeout = DEFAULT_TIMEOUT_SECONDS;
            if (timeoutStr != null && !timeoutStr.trim().isEmpty()) {
                try {
                    totalTimeout = Integer.parseInt(timeoutStr.trim());
                } catch (NumberFormatException e) {
                    System.err.println("WARNING: Invalid TIMEOUT, using default: " + DEFAULT_TIMEOUT_SECONDS);
                }
            }
            
            printHeader();
            System.out.println("Host: " + host);
            System.out.println("Port: " + port);
            System.out.println("Retry Interval: " + retryInterval + " seconds");
            System.out.println("Total Timeout: " + totalTimeout + " seconds");
            if (resultFile != null && !resultFile.trim().isEmpty()) {
                System.out.println("Result File: " + resultFile);
            }
            System.out.println("========================================");
            System.out.println();
            
            // Perform port checks with timeout and retry logic
            boolean success = checkPortWithRetry(host, port, retryInterval, totalTimeout);
            
            if (success) {
                System.out.println("✓ Port check successful!");
                writeResult(resultFile, "OK");
                System.exit(0);
            } else {
                System.err.println("✗ Port check failed!");
                writeResult(resultFile, "FAIL");
                System.exit(1);
            }
            
        } catch (Exception e) {
            System.err.println("ERROR: Unexpected error in port checker");
            System.err.println("Error message: " + e.getMessage());
            e.printStackTrace();
            System.exit(1);
        }
    }
    
    private static boolean checkPortWithRetry(String host, int port, int retryIntervalSeconds, int timeoutSeconds) {
        Instant startTime = Instant.now();
        int attemptCount = 0;
        
        while (true) {
            attemptCount++;
            Duration elapsed = Duration.between(startTime, Instant.now());
            long elapsedSeconds = elapsed.getSeconds();
            
            System.out.println("Checking if port is accepting connections (attempt at " + elapsedSeconds + "s)...");
            
            if (isPortOpen(host, port)) {
                System.out.println("✓ Port " + port + " on " + host + " is accepting connections");
                return true;
            } else {
                System.out.println("  Port not yet accepting connections");
            }
            
            // Check if we've exceeded the timeout
            if (elapsedSeconds >= timeoutSeconds) {
                System.err.println("ERROR: Timeout after " + timeoutSeconds + " seconds");
                return false;
            }
            
            // Wait before retry
            System.out.println("Port not ready yet. Waiting " + retryIntervalSeconds + "s before retry...");
            try {
                Thread.sleep(retryIntervalSeconds * 1000L);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                System.err.println("Interrupted while waiting for retry");
                return false;
            }
        }
    }
    
    private static boolean isPortOpen(String host, int port) {
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(host, port), CONNECTION_TIMEOUT_MS);
            return true;
        } catch (IOException e) {
            System.out.println("  Connection error: " + e.getMessage());
            return false;
        }
    }
    
    private static void writeResult(String resultFile, String result) {
        if (resultFile == null || resultFile.trim().isEmpty()) {
            return;
        }
        
        try {
            Files.write(Paths.get(resultFile), result.getBytes());
            System.out.println("Result written to: " + resultFile);
        } catch (IOException e) {
            System.err.println("WARNING: Could not write result file: " + e.getMessage());
        }
    }
    
    private static void printHeader() {
        System.out.println("========================================");
        System.out.println("BCCE Helper Utility v1.8.0 - Port Checker");
        System.out.println("========================================");
    }
}
