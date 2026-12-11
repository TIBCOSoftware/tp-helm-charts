# Master build script for all BCCE helper images (PowerShell)
# Builds and optionally pushes all helper container images used by BCCE Helm charts

param(
    [string]$Registry = "",
    [string]$Tag = "",
    [ValidateSet("docker", "local")]
    [string]$BuildMethod = "docker",
    [switch]$Push = $false
)

$ErrorActionPreference = "Stop"

# The helper image ships WITHOUT third-party JDBC drivers, the same way bcce-is /
# bcce-ps / bcce-cms do. A standalone build therefore has to stage the operator's own driver into
# the build context, from the `download_dir` named in build/config/configuration.properties. This
# script implements the same contract as build-push-helper.sh -- see "Resolve the operator's JDBC
# driver(s)" below -- so a Windows operator gets the same behaviour, including the build-time guard
# that fails before producing an image whose database probe could not load a driver.

# Get script directory
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Helper function for colored output
function Write-Header {
    param([string]$Message)
    Write-Host ""
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host $Message -ForegroundColor Cyan
    Write-Host "==========================================" -ForegroundColor Cyan
}

function Write-Section {
    param([string]$Message)
    Write-Host ""
    Write-Host $Message -ForegroundColor Yellow
}

function Write-Success {
    param([string]$Message)
    Write-Host "SUCCESS: $Message" -ForegroundColor Green
}

function Write-Error-Message {
    param([string]$Message)
    Write-Host "ERROR: $Message" -ForegroundColor Red
}

function Write-Info {
    param([string]$Message)
    Write-Host "INFO: $Message" -ForegroundColor Cyan
}

# Prompt for Registry if not provided
if ([string]::IsNullOrWhiteSpace($Registry)) {
    Write-Header "BCCE Helper Image Build & Push Script"
    Write-Host ""
    Write-Info "Registry is required. This is the container registry where images will be built."
    Write-Host "Examples:"
    Write-Host "  - my.registry.com:443"
    Write-Host "  - gcr.io/my-project"
    Write-Host "  - docker.io"
    Write-Host ""
    $Registry = Read-Host "Enter container registry URL (required)"
    
    if ([string]::IsNullOrWhiteSpace($Registry)) {
        Write-Error-Message "Registry cannot be empty"
        exit 1
    }
}

# Prompt for Tag if not provided
if ([string]::IsNullOrWhiteSpace($Tag)) {
    Write-Host ""
    Write-Info "Tag is the image version/tag (e.g., 1.0.0, 2.1.0, latest)"
    Write-Host ""
    Write-Info "IMPORTANT: If you change the tag from the default (1.8.0), you must update"
    Write-Host "the corresponding helperImages version in your Helm values:"
    Write-Host "  global.helperImages.helperUtility.tag: <your-new-tag>"
    Write-Host ""
    $Tag = Read-Host "Enter image tag (default: 1.8.0)" 
    
    if ([string]::IsNullOrWhiteSpace($Tag)) {
        $Tag = "1.8.0"
        Write-Info "Using default tag: $Tag"
    }
}

# Prompt for JRE location (required for Docker build)
Write-Host ""
Write-Info "OpenJDK (Eclipse Temurin) 17 RPM file is required for Docker image build."
Write-Host "Examples:"
Write-Host "  - C:\jdks\temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm"
Write-Host "  - /path/to/temurin-17-jdk-17.0.21.1.0.2-0.x86_64.rpm"
Write-Host ""
$JRELocation = ""
while ($true) {
    $JRELocation = Read-Host "Enter path of JDK RPM file (required-include the rpm file) or 'q' to cancel"

    if ($JRELocation -eq 'q' -or $JRELocation -eq 'Q') {
        Write-Error-Message "User cancelled JRE path entry. Exiting."
        exit 1
    }

    if ([string]::IsNullOrWhiteSpace($JRELocation)) {
        Write-Host "JRE location cannot be empty. Please try again." -ForegroundColor Yellow
        continue
    }

    if (-not (Test-Path $JRELocation)) {
        Write-Host "JRE file not found at: $JRELocation" -ForegroundColor Yellow
        Write-Host "Please verify the path and try again, or enter 'q' to cancel." -ForegroundColor Yellow
        continue
    }

    break
}

$JREFileName = Split-Path -Leaf $JRELocation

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
#
# This is the functional twin of the same block in build-push-helper.sh. The two are the SAME
# contract read by two shells, not two contracts -- if you change one, change the other, and keep
# both pointed at configuration.properties rather than inventing a parallel key.
####################################################################################################
$BcceePropsRepo    = Join-Path $ScriptDir "..\..\..\..\config\configuration.properties"
$BcceePropsReldist = Join-Path $ScriptDir "..\..\..\..\images\config\configuration.properties"

$ConfigProperties = $null
if (-not [string]::IsNullOrWhiteSpace($env:BCCE_CONFIG_PROPERTIES)) {
    $ConfigProperties = $env:BCCE_CONFIG_PROPERTIES
} elseif (Test-Path -LiteralPath $BcceePropsRepo) {
    $ConfigProperties = $BcceePropsRepo
} elseif (Test-Path -LiteralPath $BcceePropsReldist) {
    $ConfigProperties = $BcceePropsReldist
}

if ([string]::IsNullOrWhiteSpace($ConfigProperties) -or -not (Test-Path -LiteralPath $ConfigProperties)) {
    Write-Error-Message "configuration.properties not found."
    Write-Host "Looked for:"
    Write-Host "  $BcceePropsRepo"
    Write-Host "  $BcceePropsReldist"
    Write-Host "Set the BCCE_CONFIG_PROPERTIES environment variable to its full path, or run this"
    Write-Host "script from an unmodified BCCE source tree or product distribution."
    exit 1
}

# Resolve to a tidy absolute path so the messages below name something a user can paste.
$ConfigProperties = (Resolve-Path -LiteralPath $ConfigProperties).Path
Write-Info "Reading JDBC driver locations from: $ConfigProperties"

# Parse the .properties file into a hashtable. The regex skips blank and '#' comment lines and
# splits on the FIRST '=' only, so a Windows path or a URL in the value survives intact.
$Props = @{}
foreach ($line in (Get-Content -LiteralPath $ConfigProperties)) {
    if ($line -match '^\s*([^#=\s]+)\s*=\s*(.*?)\s*$') {
        $Props[$Matches[1]] = $Matches[2]
    }
}

$DownloadDir = $Props['download_dir']

# Same %download_dir% substitution as build-images.sh and build-push-helper.sh.
function Resolve-DriverPath {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    return $Value.Replace('%download_dir%', $DownloadDir)
}

$MysqlJar      = Resolve-DriverPath $Props['mysql_jar']
$OracleJar     = Resolve-DriverPath $Props['oracle_jar']
$MssqlJar      = Resolve-DriverPath $Props['mssql_jar']
$PostgresqlJar = Resolve-DriverPath $Props['postgresql_jar']

# Ordered so the build log lists them the way configuration.properties does.
$DriverJars = @($MysqlJar, $OracleJar, $MssqlJar, $PostgresqlJar)
$StagedDrivers = @($DriverJars | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) })

# AC 2: the BUILD fails here, naming the expected filenames. It must not produce an image that
# starts up and fails at init instead -- that failure is far from the operator's mistake and is
# the whole reason build-images.sh:179-189 has the same guard.
if ($StagedDrivers.Count -eq 0) {
    Write-Error-Message "All the jdbc driver jars are missing."
    foreach ($jar in $DriverJars) {
        Write-Host " $jar"
    }
    Write-Host "Please download at least one and update $ConfigProperties."
    Write-Host ""
    Write-Host "The helper image no longer bundles a JDBC driver. The database probe loads"
    Write-Host "the operator's own driver from /app/drivers/, staged from download_dir at build time --"
    Write-Host "the same jar the bcce-is / bcce-ps / bcce-cms images get."
    exit 1
}

# Prompt for Push if not explicitly set
if (-not $Push) {
    Write-Host ""
    $PushPrompt = Read-Host "Do you want to push images to the registry after building? (yes/no, default: no)"
    $Push = $PushPrompt -eq "yes" -or $PushPrompt -eq "y"
}

# Print banner
Write-Header "Building All BCCE Helper Images"
Write-Host "Registry: $Registry" -ForegroundColor White
Write-Host "Tag: $Tag" -ForegroundColor White
Write-Host "Build Method: $BuildMethod" -ForegroundColor White
Write-Host "Push: $Push" -ForegroundColor White
Write-Host ""

# Build method explanation
if ($BuildMethod -eq "docker") {
    Write-Info "Build Method: Docker-only (no Java required on host machine)"
    Write-Host "  - Docker will compile the JAR internally using gradle:8.14.4-jdk17"
    Write-Host "  - Faster for first-time builds"
    Write-Host "  - Recommended for most users"
} else {
    Write-Info "Build Method: Local (requires Java 17 and Gradle on host machine)"
    Write-Host "  - Will compile locally using ./build.ps1 before Docker build"
    Write-Host "  - Useful for incremental development"
    Write-Host "  - Requires: Java 17 and Gradle installed"
}

Write-Host ""
Write-Info "Make sure you are authenticated with the registry:"
Write-Host "  docker login $Registry"
Write-Host ""

# Helper images configuration
$Helpers = @(
    @{
        Dir = "bcce-helper-utility"
        Image = "bcce-helper-utility"
    }
)

$BuildSuccess = 0
$BuildFailed = 0

# Build each helper
foreach ($Helper in $Helpers) {
    Write-Section "Building $($Helper.Image)..."
    
    $HelperPath = Join-Path $ScriptDir $Helper.Dir
    
    if (-not (Test-Path $HelperPath)) {
        Write-Error-Message "Directory not found: $HelperPath"
        $BuildFailed++
        continue
    }
    
    Push-Location $HelperPath
    
    if (-not (Test-Path "build.ps1")) {
        Write-Error-Message "build.ps1 not found in $HelperPath"
        $BuildFailed++
        Pop-Location
        continue
    }
    
    $BuildFailed_Local = $false
    
    try {
        # Build method: Local compilation (only if specified)
        if ($BuildMethod -eq "local") {
            Write-Host "Step 1/3: Local compilation..."
            
            # Execute individual build script with environment variables
            $env:IMAGE_NAME = $Helper.Image
            $env:IMAGE_TAG = $Tag
            $env:REGISTRY = $Registry
            
            & .\build.ps1 | Out-Null
            
            if ($LASTEXITCODE -ne 0) {
                Write-Error-Message "Local build failed for $($Helper.Image)"
                $BuildFailed_Local = $true
            } else {
                Write-Host "  ✓ Local compilation successful"
            }
        } else {
            Write-Host "Step 1/3: Skipping local compilation (using Docker build)"
        }
        
        # Only proceed to Docker build if local build succeeded (or was skipped)
        if (-not $BuildFailed_Local) {
            # Build method: Docker compilation
            Write-Host "Step 2/3: Docker image compilation..."
            
            # Copy JRE to build directory with fixed name for Docker build
            Write-Host "  Copying JRE file to build directory..."
            Copy-Item -Path $JRELocation -Destination "jdk-bin.rpm" -Force

            # Stage the operator's JDBC driver(s) for the Dockerfile's COPY drivers/.
            #
            # /!\ NEVER REMOVE THE drivers DIRECTORY HERE. drivers/README.txt is a TRACKED file --
            # it is what makes the Dockerfile's COPY work on a fresh clone, where no build script
            # has run (git does not track empty directories, and a missing drivers/ fails the COPY
            # outright). Removing the directory would leave the repo with a deleted tracked file
            # after every build. Create it only if absent -- which is the reldist/buildpack case,
            # not the repo case -- and remove only the jars afterwards.
            Write-Host "  Staging JDBC driver(s) from download_dir..."
            New-Item -ItemType Directory -Path "drivers" -Force | Out-Null
            if (-not (Test-Path -LiteralPath "drivers\README.txt")) {
                @'
This directory is the helper utility's JDBC driver classpath (/app/drivers).

The image deliberately ships WITHOUT third-party JDBC drivers, exactly as the bcce-is,
bcce-ps and bcce-cms images do -- Oracle's ojdbc in particular is OTN-licensed and not
freely redistributable. A standalone build stages the operator's jars here from the
download_dir named in build/config/configuration.properties; a CP build leaves this
directory holding only this file and resolves the driver at runtime from the instance's
global.supplements[] bundle.
'@ | Set-Content -LiteralPath "drivers\README.txt" -Encoding UTF8
            }
            foreach ($DriverJar in $StagedDrivers) {
                Write-Host "    + $(Split-Path -Leaf $DriverJar)"
                Copy-Item -LiteralPath $DriverJar -Destination "drivers" -Force
            }

            # Build Docker image
            Write-Host "  Building Docker image..."
            & docker build -t "$($Helper.Image):$Tag" --no-cache .

            if ($LASTEXITCODE -ne 0) {
                Write-Error-Message "Docker build failed for $($Helper.Image)"
                $BuildFailed_Local = $true
            } else {
                # Clean up JRE file after successful build
                if (Test-Path "jdk-bin.rpm") {
                    Write-Host "  Cleaning up JRE file..."
                    Remove-Item -Path "jdk-bin.rpm" -Force | Out-Null
                }

                # And the staged driver JARS -- leaving a licensed third-party jar lying
                # in the source tree is the thing this ticket is about. Enumerate the jars and
                # delete those; do NOT remove the drivers directory, whose README.txt is tracked
                # and is what keeps the Dockerfile's COPY working on a fresh clone.
                Get-ChildItem -LiteralPath "drivers" -Filter "*.jar" -ErrorAction SilentlyContinue |
                    Remove-Item -Force

                # Tag for registry
                Write-Host "Step 3/3: Tagging image for registry..."
                docker tag "$($Helper.Image):$Tag" "$Registry/$($Helper.Image):$Tag"
                
                Write-Success "Built $($Helper.Image):$Tag"
                $BuildSuccess++
            }
        }
        
        # Clean up JRE file even on failure
        if ($BuildFailed_Local) {
            if (Test-Path "jdk-bin.rpm") {
                Remove-Item -Path "jdk-bin.rpm" -Force | Out-Null
            }
            # Same for the staged driver jars -- cleaned on BOTH arms, and the tracked
            # drivers/README.txt is preserved on both (see the success arm above). Harmless when
            # the local-compile arm failed before anything was staged.
            Get-ChildItem -LiteralPath "drivers" -Filter "*.jar" -ErrorAction SilentlyContinue |
                Remove-Item -Force
            $BuildFailed++
        }
    }
    catch {
        Write-Error-Message "Failed to build $($Helper.Image): $_"
        if (Test-Path "jdk-bin.rpm") {
            Remove-Item -Path "jdk-bin.rpm" -Force | Out-Null
        }
        # A throw can land here after the jars were staged, so this arm must clean them
        # too -- otherwise an exception is the one path that leaves a licensed jar in the tree.
        Get-ChildItem -LiteralPath "drivers" -Filter "*.jar" -ErrorAction SilentlyContinue |
            Remove-Item -Force
        $BuildFailed++
    }
    finally {
        Pop-Location
    }
}

# Push images if requested
if ($Push) {
    Write-Section "Pushing images to registry..."
    
    $ImagesToPush = @(
        "bcce-helper-utility"
    )
    
    $PushSuccess = 0
    $PushFailed = 0
    
    foreach ($Image in $ImagesToPush) {
        $FullImage = "$Registry/$Image`:$Tag"
        
        try {
            Write-Host "Pushing: $FullImage"
            docker push $FullImage
            Write-Success "Pushed $FullImage"
            $PushSuccess++
        }
        catch {
            Write-Error-Message "Failed to push $FullImage"
            $PushFailed++
        }
    }
    
    Write-Host ""
    Write-Host "Push Summary:"
    Write-Host "  Successful: $PushSuccess" -ForegroundColor Green
    Write-Host "  Failed: $PushFailed" -ForegroundColor $(if ($PushFailed -gt 0) { "Red" } else { "Green" })
}

# Print summary
Write-Host ""
Write-Header "Build Summary"
Write-Host "Build Successful: $BuildSuccess" -ForegroundColor Green
Write-Host "Build Failed: $BuildFailed" -ForegroundColor $(if ($BuildFailed -gt 0) { "Red" } else { "Green" })
Write-Host ""
Write-Host "Built images:"
Write-Host "  - $Registry/bcce-helper-utility:$Tag" -ForegroundColor White
Write-Host ""

if ($BuildFailed -eq 0) {
    Write-Success "All helper images built successfully!"
    Write-Host ""
    Write-Host "Next steps:"
    Write-Host "1. Verify images are available: docker images | Select-String -Pattern 'bcce-helper-utility'"
    if (-not $Push) {
        Write-Host "2. To push to registry: docker push $Registry/bcce-helper-utility:$Tag"
        Write-Host "   (First authenticate: docker login $Registry)"
    }
    Write-Host "3. Update Helm values to use:"
    Write-Host "   global.helperImages.helperUtility.registry: $Registry"
    Write-Host "   global.helperImages.helperUtility.tag: $Tag"
} else {
    $ErrorMessage = $BuildFailed.ToString() + ' build(s) failed'
    Write-Error-Message $ErrorMessage
    exit 1
}
