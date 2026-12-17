#!/bin/bash
# Master build script for all BCCE helper images
# Builds and optionally pushes all helper container images used by BCCE Helm charts

set -e

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Helper function to print colored output
print_header() {
    echo ""
    echo -e "${CYAN}==========================================${NC}"
    echo -e "${CYAN}$1${NC}"
    echo -e "${CYAN}==========================================${NC}"
}

print_section() {
    echo ""
    echo -e "${YELLOW}$1${NC}"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_info() {
    echo -e "${CYAN}ℹ $1${NC}"
}

# Prompt for Registry if not provided via environment
if [ -z "$REGISTRY" ]; then
    print_header "BCCE Helper Image Build & Push Script"
    echo ""
    print_info "Registry is required. This is the container registry where images will be built."
    echo "Examples:"
    echo "  - my.registry.com:443"
    echo "  - gcr.io/my-project"
    echo "  - docker.io"
    echo ""
    read -p "Enter container registry URL (required): " REGISTRY
    
    if [ -z "$REGISTRY" ]; then
        print_error "Registry cannot be empty"
        exit 1
    fi
fi

# Prompt for Tag if not provided via environment
if [ -z "$TAG" ]; then
    echo ""
    print_info "Tag is the image version/tag (e.g., 1.0.0, 2.1.0, latest)"
    echo ""
    print_info "IMPORTANT: If you change the tag from the default (1.8.0), you must update"
    echo "the corresponding helperImages version in your Helm values:"
    echo "  global.helperImages.helperUtility.tag: <your-new-tag>"
    echo ""
    read -p "Enter image tag (default: 1.8.0): " TAG_INPUT
    
    if [ -z "$TAG_INPUT" ]; then
        TAG="1.8.0"
        print_info "Using default tag: $TAG"
    else
        TAG="$TAG_INPUT"
    fi
fi

# Prompt for BuildMethod if not provided via environment
if [ -z "$BUILD_METHOD" ]; then
    BUILD_METHOD="docker"
fi

# Validate BUILD_METHOD
if [ "$BUILD_METHOD" != "docker" ] && [ "$BUILD_METHOD" != "local" ]; then
    print_error "Invalid BUILD_METHOD: $BUILD_METHOD. Must be 'docker' or 'local'"
    exit 1
fi

# Prompt for JRE location (required for Docker build)
echo ""
print_info "OpenJDK (Eclipse Temurin) 17 RPM file is required for Docker image build."
echo "Examples:"
echo "  - C:\\jdks\\temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm"
echo "  - /path/to/temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm"
echo ""

JRE_LOCATION=""
while true; do
    read -p "Enter path of JDK RPM file (required-include the rpm file) or 'q' to cancel: " JRE_LOCATION

    if [ "$JRE_LOCATION" = "q" ] || [ "$JRE_LOCATION" = "Q" ]; then
        print_error "User cancelled JRE path entry. Exiting."
        exit 1
    fi

    if [ -z "$JRE_LOCATION" ]; then
        echo -e "${YELLOW}JRE location cannot be empty. Please try again.${NC}"
        continue
    fi

    if [ ! -f "$JRE_LOCATION" ]; then
        echo -e "${YELLOW}JRE file not found at: $JRE_LOCATION${NC}"
        echo -e "${YELLOW}Please verify the path and try again, or enter 'q' to cancel.${NC}"
        continue
    fi

    # valid path provided
    break
done

JRE_FILENAME=$(basename "$JRE_LOCATION")

####################################################################################################
# Resolve the operator's JDBC driver(s) from download_dir.
#
# The helper image no longer bundles a driver (AC 1), so a STANDALONE build has to stage the
# operator's own jar into the build context exactly as build-images.sh already stages it into each
# service image's lib/. The contract is the EXISTING one in configuration.properties -- download_dir
# plus the four %download_dir%/<jar> keys -- so there is nothing new for the operator to configure.
#
# TWO LAYOUTS, and a single hard-coded relative path works in one and silently fails in the other
# (the customer's). In the repo the properties file is build/config/; in the shipped product it is
# images/config/, while this script sits at deployment/helm/bcce/helpers/ in both. Try both, and
# name both if neither resolves.
####################################################################################################
BCCE_PROPS_REPO="${SCRIPT_DIR}/../../../../config/configuration.properties"
BCCE_PROPS_RELDIST="${SCRIPT_DIR}/../../../../images/config/configuration.properties"

if [ -n "${BCCE_CONFIG_PROPERTIES:-}" ]; then
    CONFIG_PROPERTIES="$BCCE_CONFIG_PROPERTIES"
elif [ -f "$BCCE_PROPS_REPO" ]; then
    CONFIG_PROPERTIES="$BCCE_PROPS_REPO"
elif [ -f "$BCCE_PROPS_RELDIST" ]; then
    CONFIG_PROPERTIES="$BCCE_PROPS_RELDIST"
else
    CONFIG_PROPERTIES=""
fi

if [ -z "$CONFIG_PROPERTIES" ] || [ ! -f "$CONFIG_PROPERTIES" ]; then
    print_error "configuration.properties not found."
    echo "Looked for:"
    echo "  $BCCE_PROPS_REPO"
    echo "  $BCCE_PROPS_RELDIST"
    echo "Set BCCE_CONFIG_PROPERTIES to its full path, or run this script from an unmodified"
    echo "BCCE source tree or product distribution."
    exit 1
fi

print_info "Reading JDBC driver locations from: $CONFIG_PROPERTIES"

# Same parsing loop and the same %download_dir% substitution as build-images.sh:47-86,166-170 --
# copied rather than reimplemented, so the two cannot drift in parsing behaviour.
while IFS="=" read name val
do
	if [ "$name" = "mysql_jar" ]; then
		mysql_jar=$val
		continue;
	fi
	if [ "$name" = "oracle_jar" ]; then
		oracle_jar=$val
		continue;
	fi
	if [ "$name" = "mssql_jar" ]; then
		mssql_jar=$val
		continue;
	fi
	if [ "$name" = "postgresql_jar" ]; then
		postgresql_jar=$val
		continue;
	fi
	if [ "$name" = "download_dir" ]; then
		download_dir=$val
		continue;
	fi
done < "$CONFIG_PROPERTIES"

# String replacement
mysql_jar=${mysql_jar//%download_dir%/$download_dir}
oracle_jar=${oracle_jar//%download_dir%/$download_dir}
mssql_jar=${mssql_jar//%download_dir%/$download_dir}
postgresql_jar=${postgresql_jar//%download_dir%/$download_dir}

# AC 2: the BUILD fails here, naming the expected filenames. It must not produce an image that
# starts up and fails at init instead -- that failure is far from the operator's mistake and is
# the whole reason build-images.sh:179-189 has the same guard.
if [ ! -f "$mysql_jar" -a ! -f "$oracle_jar" -a ! -f "$mssql_jar" -a ! -f "$postgresql_jar" ]; then
    print_error "All the jdbc driver jars are missing."
    echo " $mysql_jar"
    echo " $oracle_jar"
    echo " $mssql_jar"
    echo " $postgresql_jar"
    echo "Please download at least one and update $CONFIG_PROPERTIES."
    echo ""
    echo "The helper image no longer bundles a JDBC driver. The database probe loads"
    echo "the operator's own driver from /app/drivers/, staged from download_dir at build time --"
    echo "the same jar the bcce-is / bcce-ps / bcce-cms images get."
    exit 1
fi

# Prompt for Push
echo ""
read -p "Do you want to push images to the registry after building? (yes/no, default: no): " PUSH_INPUT

if [ "$PUSH_INPUT" = "yes" ] || [ "$PUSH_INPUT" = "y" ]; then
    PUSH="true"
else
    PUSH="false"
fi

# Print banner
print_header "Building All BCCE Helper Images"
echo "Registry: $REGISTRY"
echo "Tag: $TAG"
echo "Build Method: $BUILD_METHOD"
echo "Push: $PUSH"
echo ""

# Build method explanation
if [ "$BUILD_METHOD" = "docker" ]; then
    print_info "Build Method: Docker-only (no Java required on host machine)"
    echo "  - Docker will compile the JAR internally using gradle:8.14.4-jdk17"
    echo "  - Faster for first-time builds"
    echo "  - Recommended for most users"
else
    print_info "Build Method: Local (requires Java 17 and Gradle on host machine)"
    echo "  - Will compile locally using ./build.sh before Docker build"
    echo "  - Useful for incremental development"
    echo "  - Requires: Java 17 and Gradle installed"
fi

echo ""
print_info "Make sure you are authenticated with the registry:"
echo "  docker login $REGISTRY"
echo ""

# Array of helpers to build
declare -a HELPERS=(
    "bcce-helper-utility|bcce-helper-utility"
)

BUILD_SUCCESS=0
BUILD_FAILED=0

# Build each helper
for helper_config in "${HELPERS[@]}"; do
    IFS='|' read -r HELPER_DIR HELPER_IMAGE <<< "$helper_config"
    
    print_section "Building $HELPER_IMAGE..."
    
    HELPER_PATH="${SCRIPT_DIR}/${HELPER_DIR}"
    
    if [ ! -d "$HELPER_PATH" ]; then
        print_error "Directory not found: $HELPER_PATH"
        BUILD_FAILED=$((BUILD_FAILED + 1))
        continue
    fi
    
    cd "$HELPER_PATH"
    
    if [ ! -f "build.sh" ]; then
        print_error "build.sh not found in $HELPER_PATH"
        BUILD_FAILED=$((BUILD_FAILED + 1))
        cd "$SCRIPT_DIR"
        continue
    fi
    
    # Execute individual build script with environment variables (only if local method)
    if [ "$BUILD_METHOD" = "local" ]; then
        echo "Step 1/3: Local compilation..."
        
        if IMAGE_NAME="$HELPER_IMAGE" \
           IMAGE_TAG="$TAG" \
           REGISTRY="$REGISTRY" \
           bash build.sh; then
            echo "  ✓ Local compilation successful"
        else
            print_error "Local build failed for $HELPER_IMAGE"
            BUILD_FAILED=$((BUILD_FAILED + 1))
            cd "$SCRIPT_DIR"
            continue
        fi
    else
        echo "Step 1/3: Skipping local compilation (using Docker build)"
    fi
    
    # Build method: Docker compilation
    echo "Step 2/3: Docker image compilation..."
    
    # Copy JRE to build directory with fixed name for Docker build
    echo "  Copying JRE file to build directory..."
    cp "$JRE_LOCATION" jdk-bin.rpm

    # Stage the operator's JDBC driver(s) for the Dockerfile's COPY drivers/.
    #
    # ⚠ NEVER `rm -rf drivers` HERE. drivers/README.txt is a TRACKED file -- it is what makes
    # the Dockerfile's COPY work on a fresh clone, where no build script has run (git does not
    # track empty directories, and a missing drivers/ fails the COPY outright). Deleting the
    # directory would leave the repo with a deleted tracked file after every build. Create it
    # only if absent -- which is the reldist/buildpack case, not the repo case -- and remove
    # only the jars afterwards.
    echo "  Staging JDBC driver(s) from download_dir..."
    mkdir -p drivers
    if [ ! -f drivers/README.txt ]; then
        cat > drivers/README.txt <<'DRIVERS_README'
This directory is the helper utility's JDBC driver classpath (/app/drivers).

The image deliberately ships WITHOUT third-party JDBC drivers, exactly as the bcce-is,
bcce-ps and bcce-cms images do -- Oracle's ojdbc in particular is OTN-licensed and not
freely redistributable. A standalone build stages the operator's jars here from the
download_dir named in build/config/configuration.properties; a CP build leaves this
directory holding only this file and resolves the driver at runtime from the instance's
global.supplements[] bundle.
DRIVERS_README
    fi
    for driver_jar in "$mysql_jar" "$oracle_jar" "$mssql_jar" "$postgresql_jar"; do
        if [ -f "$driver_jar" ]; then
            echo "    + $(basename "$driver_jar")"
            cp -f "$driver_jar" drivers/
        fi
    done

    # Build Docker image
    echo "  Building Docker image..."
    if docker build -t "$HELPER_IMAGE:$TAG" --no-cache .; then
        # Clean up JRE file after successful build
        if [ -f "jdk-bin.rpm" ]; then
            rm -f jdk-bin.rpm
        fi
        # And the staged driver JARS -- leaving a licensed third-party jar lying
        # in the source tree is the thing this ticket is about. `rm -f drivers/*.jar`, NOT
        # `rm -rf drivers`: drivers/README.txt is tracked and is what keeps the Dockerfile's
        # COPY working on a fresh clone.
        rm -f drivers/*.jar

        # Tag for registry
        echo "Step 3/3: Tagging image for registry..."
        docker tag "$HELPER_IMAGE:$TAG" "$REGISTRY/$HELPER_IMAGE:$TAG"
        print_success "Built $HELPER_IMAGE:$TAG"
        BUILD_SUCCESS=$((BUILD_SUCCESS + 1))
    else
        print_error "Docker build failed for $HELPER_IMAGE"
        # Clean up JRE file even on failure
        if [ -f "jdk-bin.rpm" ]; then
            rm -f jdk-bin.rpm
        fi
        # Same for the staged driver jars -- cleaned on BOTH arms, and the
        # tracked drivers/README.txt is preserved on both (see the success arm above).
        rm -f drivers/*.jar
        BUILD_FAILED=$((BUILD_FAILED + 1))
    fi
    
    cd "$SCRIPT_DIR"
done

# Push images if requested
if [ "$PUSH" = "true" ]; then
    print_section "Pushing images to registry..."
    print_info "Make sure you are authenticated: docker login $REGISTRY"
    echo ""
    
    IMAGES_TO_PUSH=(
        "bcce-helper-utility"
    )
    
    PUSH_SUCCESS=0
    PUSH_FAILED=0
    
    for image in "${IMAGES_TO_PUSH[@]}"; do
        FULL_IMAGE="${REGISTRY}/${image}:${TAG}"
        LOCAL_IMAGE="${image}:${TAG}"
        
        echo ""
        echo "Pushing: $FULL_IMAGE"
        
        # Tag the local image with registry if not already tagged
        docker tag "$LOCAL_IMAGE" "$FULL_IMAGE"
        
        if docker push "$FULL_IMAGE"; then
            print_success "Pushed $FULL_IMAGE"
            PUSH_SUCCESS=$((PUSH_SUCCESS + 1))
        else
            print_error "Failed to push $FULL_IMAGE"
            PUSH_FAILED=$((PUSH_FAILED + 1))
        fi
    done
    
    echo ""
    echo "Push Summary:"
    echo "  Successful: $PUSH_SUCCESS"
    echo "  Failed: $PUSH_FAILED"
fi

# Print summary
echo ""
print_header "Build Summary"
echo "Build Successful: $BUILD_SUCCESS"
echo "Build Failed: $BUILD_FAILED"
echo ""
echo "Built images:"
echo "  - $REGISTRY/bcce-helper-utility:$TAG"
echo ""

if [ $BUILD_FAILED -eq 0 ]; then
    print_success "All helper images built successfully!"
    echo ""
    echo "Next steps:"
    echo "1. Verify images are available: docker images | grep bcce-helper-utility"
    if [ "$PUSH" = "false" ]; then
        echo "2. To push to registry: docker push $REGISTRY/bcce-helper-utility:$TAG"
        echo "   (First authenticate: docker login $REGISTRY)"
    fi
    echo "3. Update Helm values to use:"
    echo "   global.helperImages.helperUtility.registry: $REGISTRY"
    echo "   global.helperImages.helperUtility.tag: $TAG"
    exit 0
else
    print_error "$BUILD_FAILED build(s) failed!"
    exit 1
fi
