{{- /* LOCAL TIBCO MOD (PCP-28528) — re-apply on upstream mcp-stack re-vendor, together with the image-pairing block
       in "mcp-stack.image" (templates/_helpers.tpl).
       FALLBACK for a STANDALONE mcp-stack install: no shipped pins, so "mcp-stack.image" checks no tag/digest
       pairing. Under the tp-mcp-gateway parent this define is OVERRIDDEN by the parent's generated
       templates/_image-pins.tpl: named templates are shared across a chart and its sub-charts, and Helm parses the
       deeper (sub-chart) templates first, so the parent's definition of the same name wins.
       Do not add pins here: the parent's values.yaml is their only source (dev/gen-mcp-gateway-image-pins.sh). */ -}}
{{- define "tp-mcp-gateway.imagePins" -}}{}{{- end -}}
