# TIBCO CP BCCE Chart

## Installation

1. Update your local Helm repository with the latest charts:

```bash
helm repo update
```

2. Extract the values from your existing `platform-base` release into a new file. The `tibco-cp-bc` chart uses the common values from the `platform-base` chart.

```bash
helm get values -n <control_plane_namespace> platform-base > tibco-cp-bc-values.yaml
```

3. Review the generated `tibco-cp-bc-values.yaml` file and make any necessary customizations for your environment.

4. Install the `tibco-cp-bc` chart using the values file you just created:

```bash
helm upgrade --install -n <control_plane_namespace> tibco-cp-bc tibco-platform-public/tibco-cp-bc --version=1.0.0 -f tibco-cp-bc-values.yaml
```

## Cleanup Job

5. (Optional): To clean up EFS data during the uninstallation of the `tibco-cp-bc` chart, install the chart using the following command:

```bash
helm upgrade --install -n <control_plane_namespace> tibco-cp-bc tibco-platform-public/tibco-cp-bc --version=1.0.0 -f tibco-cp-bc-values.yaml --set bc-recipes.recipeCleanupJob=true
```

## Uninstallation

### Before you begin:

Delete your deployed BCCE apps before uninstalling the `tibco-cp-bc` chart. If you do not delete the BCCE apps, they will continue to run but cannot be accessed from the UI.

To uninstall the `tibco-cp-bc` chart, run the following command:

```bash
helm uninstall -n <control_plane_namespace> tibco-cp-bc
```

### Note:

- If you install the `tibco-cp-bc` chart with the cleanup flag set to true (--set bc-recipes.recipeCleanupJob=true), then BCCE-specific EFS data is cleaned up automatically during uninstallation.

- If you did not set the cleanup flags during installation and need to clean up EFS data, re-install the `tibco-cp-bc` chart with the cleanup flags enabled using the following command, then uninstall the chart:

```bash
helm get values -n <control_plane_namespace> tibco-cp-bc -o yaml | helm upgrade --install -n <control_plane_namespace> tibco-cp-bc tibco-platform-public/tibco-cp-bc --version=1.0.0 --set bc-recipes.recipeCleanupJob=true -f -
```
