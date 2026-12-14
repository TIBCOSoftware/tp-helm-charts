package com.tibco.bcce.helper.checker;

import java.io.BufferedWriter;
import java.io.IOException;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.time.Duration;
import java.time.Instant;

/**
 * HTTP URL checker for BCCE init containers
 * 
 * This utility validates HTTP endpoint availability before starting BCCE application containers.
 * Supports configurable retry logic, timeouts, and expected status codes.
 * 
 * Environment Variables:
 * - URL (required): HTTP endpoint URL to check
 * - METHOD (optional): HTTP method (default: GET)
 * - EXPECTED_STATUS (optional): Expected HTTP status code(s), comma-separated (default: 200)
 *                               Examples: "200" or "200,302" or "200,201,302"
 * - RETRY_INTERVAL (optional): Interval between retries in seconds (default: 5)
 * - TIMEOUT (optional): Total timeout in seconds (default: 300)
 * - RESULT_FILE (optional): File path to write result (OK/FAIL)
 * 
 * Exit codes:
 * - 0: URL check successful
 * - 1: URL check failed or error occurred
 * 
 * @author TIBCO BCCE Team
 * @version 1.8.0
 */
public class UrlChecker {
    
    private static final int DEFAULT_TIMEOUT_SECONDS = 300;
    private static final int DEFAULT_RETRY_INTERVAL_SECONDS = 5;
    private static final int DEFAULT_EXPECTED_STATUS = 200;
    
    public static void main(String[] args) {
        try {
            // Read configuration from environment variables
            String url = System.getenv("URL");
            String method = System.getenv("METHOD");
            String expectedStatusStr = System.getenv("EXPECTED_STATUS");
            String retryIntervalStr = System.getenv("RETRY_INTERVAL");
            String timeoutStr = System.getenv("TIMEOUT");
            String resultFile = System.getenv("RESULT_FILE");
            
            if (url == null || url.trim().isEmpty()) {
                System.err.println("ERROR: URL environment variable is required");
                writeResult(resultFile, "FAIL");
                System.exit(1);
                return;
            }
            
            if (method == null || method.trim().isEmpty()) {
                method = "GET";
            }
            
            // Parse expected status codes (supports single value or comma-separated list)
            int[] expectedStatuses = new int[]{DEFAULT_EXPECTED_STATUS};
            if (expectedStatusStr != null && !expectedStatusStr.trim().isEmpty()) {
                try {
                    String[] statusParts = expectedStatusStr.split(",");
                    expectedStatuses = new int[statusParts.length];
                    for (int i = 0; i < statusParts.length; i++) {
                        expectedStatuses[i] = Integer.parseInt(statusParts[i].trim());
                    }
                } catch (NumberFormatException e) {
                    System.err.println("WARNING: Invalid EXPECTED_STATUS format, using default: " + DEFAULT_EXPECTED_STATUS);
                    expectedStatuses = new int[]{DEFAULT_EXPECTED_STATUS};
                }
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
            System.out.println("URL: " + url);
            System.out.println("Method: " + method);
            System.out.print("Expected Status: ");
            for (int i = 0; i < expectedStatuses.length; i++) {
                System.out.print(expectedStatuses[i]);
                if (i < expectedStatuses.length - 1) {
                    System.out.print(", ");
                }
            }
            System.out.println();
            System.out.println("Retry Interval: " + retryInterval + " seconds");
            System.out.println("Total Timeout: " + totalTimeout + " seconds");
            if (resultFile != null && !resultFile.trim().isEmpty()) {
                System.out.println("Result File: " + resultFile);
            }
            System.out.println("========================================");
            System.out.println();
            
            // Perform URL checks with timeout and retry logic
            boolean success = checkUrlWithRetry(url, method, expectedStatuses, retryInterval, totalTimeout);
            
            if (success) {
                System.out.println("✓ URL check successful!");
                writeResult(resultFile, "OK");
                System.exit(0);
            } else {
                System.err.println("✗ URL check failed!");
                writeResult(resultFile, "FAIL");
                System.exit(1);
            }
            
        } catch (Exception e) {
            System.err.println("ERROR: Unexpected error in URL checker");
            System.err.println("Error message: " + e.getMessage());
            e.printStackTrace();
            System.exit(1);
        }
    }
    
    private static boolean checkUrlWithRetry(String url, String method, int[] expectedStatuses,
                                             int retryIntervalSeconds, int timeoutSeconds) {
        Instant startTime = Instant.now();
        int attemptCount = 0;
        
        while (true) {
            attemptCount++;
            Duration elapsed = Duration.between(startTime, Instant.now());
            long elapsedSeconds = elapsed.getSeconds();
            
            System.out.println("Checking if endpoint is available (attempt at " + elapsedSeconds + "s)...");
            
            try {
                int responseCode = getHttpStatus(url, method);
                System.out.println("  Response Status: " + responseCode);
                
                // Check if response code matches any of the expected statuses
                boolean isExpected = false;
                for (int expectedStatus : expectedStatuses) {
                    if (responseCode == expectedStatus) {
                        isExpected = true;
                        break;
                    }
                }
                
                if (isExpected) {
                    System.out.print("✓ Endpoint returned expected status code: ");
                    for (int i = 0; i < expectedStatuses.length; i++) {
                        System.out.print(expectedStatuses[i]);
                        if (i < expectedStatuses.length - 1) {
                            System.out.print(", ");
                        }
                    }
                    System.out.println(" (Got: " + responseCode + ")");
                    return true;
                } else {
                    System.out.print("  Expected: ");
                    for (int i = 0; i < expectedStatuses.length; i++) {
                        System.out.print(expectedStatuses[i]);
                        if (i < expectedStatuses.length - 1) {
                            System.out.print(", ");
                        }
                    }
                    System.out.println(", Got: " + responseCode);
                }
            } catch (IOException e) {
                System.out.println("  Connection error: " + e.getMessage());
            }
            
            // Check if we've exceeded the timeout
            if (elapsedSeconds >= timeoutSeconds) {
                System.err.println("ERROR: Timeout after " + timeoutSeconds + " seconds");
                return false;
            }
            
            // Wait before retry
            System.out.println("Endpoint not ready yet. Waiting " + retryIntervalSeconds + "s before retry...");
            try {
                Thread.sleep(retryIntervalSeconds * 1000L);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                System.err.println("Interrupted while waiting for retry");
                return false;
            }
        }
    }
    
    private static int getHttpStatus(String urlString, String method) throws IOException {
        URL url = new URL(urlString);
        HttpURLConnection connection = (HttpURLConnection) url.openConnection();
        
        try {
            // Set method
            connection.setRequestMethod(method.toUpperCase());
            
            // Set timeout to 10 seconds for individual request
            connection.setConnectTimeout(10000);
            connection.setReadTimeout(10000);
            
            // Disable automatic redirects to get the actual status code
            connection.setInstanceFollowRedirects(false);
            
            // Get the response code
            return connection.getResponseCode();
        } finally {
            connection.disconnect();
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
        System.out.println("BCCE Helper Utility v1.8.0 - URL Checker");
        System.out.println("========================================");
    }
}
