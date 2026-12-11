# Place your BCCE license file here

This directory is used for storing the license file when using file-based licensing.

## Usage

1. Copy your license file to this directory:
   ```
   bcce/config/license.txt
   ```
   or
   ```
   bcce/config/license.bin
   ```

2. Configure the chart to use the license file in `values.yaml`:
   ```yaml
   global:
     license:
       enabled: true
       type: "file"
       filePath: "config/license.txt"
   ```

3. Deploy:
   ```bash
   helm install bcce02 ./bcce -f values.yaml -n helm02
   ```

The chart will automatically read the license file and create a secret named `<release-name>-bcce-license`.

## File Format

- Supported formats: `.txt`, `.bin`, or any text/binary license file
- The file will be base64-encoded automatically when creating the secret
- File name will be preserved in the secret (e.g., `license.txt` → secret key `license.txt`)

## Notes

- This folder is gitignored by default (license files should not be committed)
- Ensure the file path in `values.yaml` matches your actual file name
- Licensing is configured ONLY at `global.license` (BCCE-6027). There is no
  per-subchart `license` tier and no `bcce-is/config/` directory; setting a
  chart-level `license` key is a hard render error naming the replacement.

# Place your GS startup token files here (standalone only)

This directory is also used for folder-based supply of the Gateway Server (GS)
startup token (`global.gsToken.dir`, BCCE-6216) — a second source behind
`--set-file global.gsToken.content.*`, not a replacement for it.

## Usage

1. Export the token from **bcce-as** (System Settings → General → Installation
   Properties → *Export GS configuration*, standalone only) and copy the three
   mandatory files into this directory:
   ```
   bcce/config/gstoken/hostKey
   bcce/config/gstoken/peerCert
   bcce/config/gstoken/intercompProps
   ```
   and, only if needed, the two optional files:
   ```
   bcce/config/gstoken/intercompJMSCert   # JMS over SSL
   bcce/config/gstoken/jmsOAuth2Cert      # JMS OAuth2
   ```

2. Run `helm upgrade`/`install` **from this chart directory** — no `--set-file`
   needed. `global.gsToken.dir` already defaults to `config/gstoken`.

3. `--set-file global.gsToken.content.<key>` still wins if you set it: precedence
   is `content.<key>` (even if blank) over the folder over absent, silently.

## Notes

- This folder is gitignored by default (BCCE-6216 — same patterns in
  `config/.gitignore` that already covered it), same as the license file above.
  It ships no default content and is never committed.
- Standalone only, and only installing from a directory you control: `.Files.Get`
  cannot read outside the chart package, so this has no effect for a chart-repo /
  ChartMuseum install, and it does nothing at all on `installMode: cp` (bcce-cms
  writes the token there, at runtime, outside Helm).
- A folder file that is empty or missing both resolve as **absent**, not blank —
  a folder with three broken files looks identical to an empty folder. Stage real
  files or none; there is no render-time diagnostic distinguishing the two.
- Rotating via this folder does **not** roll the `bcce-gs` pod automatically; a
  `kubectl rollout restart` is required. Full detail:
  `bcce/charts/bcce-gs/documentation/README.md`'s rotation section.
- Full operational detail, precedence, and the old pre-v3 path this replaces:
  `bcce/charts/bcce-gs/documentation/README.md`.
