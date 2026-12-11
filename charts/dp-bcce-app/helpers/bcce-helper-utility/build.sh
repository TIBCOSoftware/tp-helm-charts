#!/bin/bash
# Build script for BCCE Helper Utility (Linux/Mac)

set -e

echo "========================================="
echo "BCCE Helper Utility - Build Script"
echo "========================================="
echo ""

# Check if Gradle wrapper exists
if [ ! -f "./gradlew" ]; then
    echo "ERROR: gradlew not found. Run this script from the bcce-helper-utility directory."
    exit 1
fi

# Make gradlew executable
chmod +x ./gradlew

# Clean and build
echo "Building JAR with Gradle..."
./gradlew clean fatJar --no-daemon

# Check if build was successful
if [ $? -eq 0 ]; then
    echo ""
    echo "========================================="
    echo "✓ Build successful!"
    echo "========================================="
    echo ""
    echo "Output JAR:"
    ls -lh build/libs/*-all.jar
    echo ""
    echo "To test the utility:"
    echo "  Database check (this JAR bundles NO JDBC driver -- name yours on -cp,"
    echo "  the way /app/bcce-helper-utility.sh does inside the image):"
    echo "    java -cp build/libs/bcce-helper-utility-1.8.0-all.jar:/path/to/mysql-connector-j-26.10.0.jar \\"
    echo "         com.tibco.bcce.helper.HelperUtility database"
    echo ""
    echo "  Search check:"
    echo "    java -jar build/libs/bcce-helper-utility-1.8.0-all.jar search"
    echo ""
    echo "  URL check:"
    echo "    java -jar build/libs/bcce-helper-utility-1.8.0-all.jar checkurl"
    echo ""
    echo "  Port check:"
    echo "    java -jar build/libs/bcce-helper-utility-1.8.0-all.jar checkport"
    echo ""
else
    echo ""
    echo "========================================="
    echo "✗ Build failed!"
    echo "========================================="
    exit 1
fi
