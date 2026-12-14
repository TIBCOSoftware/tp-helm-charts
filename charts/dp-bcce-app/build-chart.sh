#!/bin/bash

# ============================================================================
# BCCE Umbrella Chart - lint and package
#
# Usage:
#   ./build-chart.sh [output-dir] [-f your-values.yaml]
#
#   output-dir        where the .tgz is written (default: this directory)
#   -f <values.yaml>  lint against your own values instead of the shipped
#                     values-example.yaml. Recommended: it validates the
#                     configuration you are actually going to install.
#
# You do NOT need to package this chart to install it. Helm installs straight
# from the directory:
#
#   helm install bcce . -n bcce --create-namespace -f your-values.yaml
#
# Package when you need a single versioned artifact - to upload to an internal
# chart repository (ChartMuseum, Harbor, Artifactory, Nexus, an OCI registry),
# to archive an auditable copy of exactly what was deployed, or to carry the
# chart into an air-gapped environment. `helm push` requires a packaged chart;
# it cannot push a directory.
#
# Functional twin of build-chart.ps1.
# ============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_DIR="."
VALUES_FILE="$SCRIPT_DIR/values-example.yaml"
VALUES_SOURCE="shipped example"

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--values)
            [ -n "${2:-}" ] || { echo "[FAILED] -f needs a values file"; exit 1; }
            VALUES_FILE="$2"; VALUES_SOURCE="your values"; shift 2 ;;
        -h|--help)
            sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)
            OUTPUT_DIR="$1"; shift ;;
    esac
done

echo "========================================"
echo "BCCE Umbrella Chart"
echo "========================================"
echo ""

# Step 1: Lint.
#
# A values file is required, not optional: this chart needs a database
# connection and an image tag it cannot invent, so linting with no values
# reports a failure on a perfectly good chart. Linting against
# values-example.yaml proves the chart itself is sound; linting against your
# own file (-f) additionally proves your configuration is.
echo "[1/3] Linting chart ($VALUES_SOURCE: $(basename "$VALUES_FILE"))..."
if [ ! -f "$VALUES_FILE" ]; then
    echo "[FAILED] values file not found: $VALUES_FILE"
    exit 1
fi
LINT_EXIT=0
helm lint "$SCRIPT_DIR" -f "$VALUES_FILE" || LINT_EXIT=$?
if [ "$LINT_EXIT" -ne 0 ]; then
    echo "[FAILED] helm lint exited $LINT_EXIT - not packaging"
    exit 1
fi
echo "[OK] Lint passed"
echo ""

# Step 2: Render (BCCE-6027).
#
# LINT ALONE IS NOT A GATE, AND THIS STEP IS WHY. `helm lint` reports a
# template `fail` as an [INFO] line and STILL EXITS 0. Measured: setting a
# retired key that bcceCommon.assertRemovedValues rejects by name gives
#   helm lint     -> rc=0, zero [ERROR] lines
#   helm template -> rc=1
# so every fail-based guard this chart owns -- the ~23 assertRemovedValues
# entries, bcceCommon.db.assertComplete, search.assertComplete, the cp ingress
# fail-fasts, bcceCommon.imageTag -- was invisible to the packaging gate. A
# chart whose own guards were all firing would lint clean and ship.
#
# `helm template` surfaces exactly those, so run it before packaging. Output is
# discarded: this is a gate, not a generator.
echo "[2/3] Rendering chart (proves the chart's own guards pass)..."
RENDER_EXIT=0
helm template bcce-release "$SCRIPT_DIR" -f "$VALUES_FILE" >/dev/null || RENDER_EXIT=$?
if [ "$RENDER_EXIT" -ne 0 ]; then
    echo "[FAILED] helm template exited $RENDER_EXIT - not packaging"
    echo "         Re-run without >/dev/null to see the message:"
    echo "         helm template bcce-release . -f $(basename "$VALUES_FILE")"
    exit 1
fi
echo "[OK] Render passed"
echo ""

# Step 3: Package.
echo "[3/3] Packaging chart..."
cd "$SCRIPT_DIR"
HELM_EXIT=0
helm package . --destination "$OUTPUT_DIR" || HELM_EXIT=$?
if [ "$HELM_EXIT" -ne 0 ]; then
    echo "[FAILED] helm package exited $HELM_EXIT"
    exit 1
fi

PACKAGED_FILE=$(ls -t "$OUTPUT_DIR"/bcce-*.tgz 2>/dev/null | head -1)
if [ ! -f "$PACKAGED_FILE" ]; then
    echo "[FAILED] Failed to package chart"
    exit 1
fi

echo ""
echo "========================================"
echo "Packaged: $(basename "$PACKAGED_FILE")"
echo "========================================"
echo ""
echo "Install it:"
echo "  helm install bcce $PACKAGED_FILE -n bcce --create-namespace -f your-values.yaml"
echo "Or upload it to your chart repository, e.g.:"
echo "  helm push $(basename "$PACKAGED_FILE") oci://<your-registry>/charts"
echo ""
