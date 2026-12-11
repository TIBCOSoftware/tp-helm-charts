# Build script for BCCE Helper Utility (Windows PowerShell)
#
# This compiles the fat JAR only -- it does not build the image, and the JAR it produces
# contains NO third-party JDBC driver. That is why the `database` recipe printed at the end uses
# `java -cp` and names a driver jar, while the other three still use `java -jar`: only the database
# check needs one. For the image build (which stages the driver from download_dir), use
# ..\build-push-helper.ps1; at runtime /app/bcce-helper-utility.sh assembles the -cp itself.
# Functional twin of build.sh -- keep the two recipes in step.

Write-Host "=========================================" -ForegroundColor Cyan
Write-Host "BCCE Helper Utility - Build Script" -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host ""

# Check if Gradle wrapper exists
if (-Not (Test-Path ".\gradlew.bat")) {
    Write-Host "ERROR: gradlew.bat not found. Run this script from the bcce-helper-utility directory." -ForegroundColor Red
    exit 1
}

# Clean and build
Write-Host "Building JAR with Gradle..." -ForegroundColor Yellow
& .\gradlew.bat clean fatJar --no-daemon

# Check if build was successful
if ($LASTEXITCODE -eq 0) {
    Write-Host ""
    Write-Host "=========================================" -ForegroundColor Green
    Write-Host "SUCCESS: Build successful!" -ForegroundColor Green
    Write-Host "=========================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "Output JAR:" -ForegroundColor Cyan
    Get-ChildItem build\libs\*-all.jar | Format-Table Name, Length -AutoSize
    Write-Host ""
    Write-Host "To test the utility:" -ForegroundColor Yellow
    Write-Host "  Database check (this JAR bundles NO JDBC driver -- name yours on -cp," -ForegroundColor Cyan
    Write-Host "  the way /app/bcce-helper-utility.sh does inside the image):" -ForegroundColor Cyan
    Write-Host "    java -cp build\libs\bcce-helper-utility-1.8.0-all.jar;C:\path\to\mysql-connector-j-26.10.0.jar ``"
    Write-Host "         com.tibco.bcce.helper.HelperUtility database"
    Write-Host ""
    Write-Host "  Search check:" -ForegroundColor Cyan
    Write-Host "    java -jar build\libs\bcce-helper-utility-1.8.0-all.jar search"
    Write-Host ""
    Write-Host "  URL check:" -ForegroundColor Cyan
    Write-Host "    java -jar build\libs\bcce-helper-utility-1.8.0-all.jar checkurl"
    Write-Host ""
    Write-Host "  Port check:" -ForegroundColor Cyan
    Write-Host "    java -jar build\libs\bcce-helper-utility-1.8.0-all.jar checkport"
    Write-Host ""
} else {
    Write-Host ""
    Write-Host "=========================================" -ForegroundColor Red
    Write-Host "ERROR: Build failed!" -ForegroundColor Red
    Write-Host "=========================================" -ForegroundColor Red
    exit 1
}
