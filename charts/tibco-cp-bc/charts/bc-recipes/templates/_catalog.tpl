{{/*
Copyright © 2026. Cloud Software Group, Inc.
This file is subject to the license terms contained
in the license file that is distributed with this file.

BCCE-6009 — catalog computation. THE ONLY VERSION COMPARISON IN THE STACK, and it is
integer arithmetic; no string version is ever compared anywhere.

WHY THIS EXISTS. Before this, every capability version hand-wrote its own protocol list AND
a matching compatibility block inside one shared values.yaml map. Adding a BCCE version
meant re-typing seven ids/repos/tags plus the compatibility map, and every omission failed
SILENTLY — an unlisted protocol is simply not offered, with no error. Here each releasing
unit owns one fragment file stating its own BCCE floor, and the chart derives the offered
lists and the compatibility rows from those floors at render time.

THE FRAGMENTS ARE PER CAPABILITY VERSION. Everything one capability version offers lives
under catalog/<capabilityVersion>/ and nowhere else:

    catalog/1.8.0/core.yaml            chartVersion, imageTag, protocol/supplementDeliveryMode,
                                       subcharts, bcce[], supplements[]
    catalog/1.8.0/{protocols,services,components}/*.yaml
    catalog/<next>/…                   the same shape, independently

⚠️ BCCE-6322 REMOVED capability version 1.7.1 — a placeholder that was never going to ship,
whose published chart pin could not accept the round-6 artifact contract. `ls catalog/` is
the authority on which versions exist; this comment deliberately does not restate a count.
Nothing in the code below changed for it: every version lookup is a glob or a range, never
an index or an arithmetic over a count. What DID change is the prose — the "the two
versions" comparisons that remain in this file are now HISTORY, and are marked as such.

⚠️ THAT IS A DELIBERATE TRADE-OFF, NOT AN OVERSIGHT, AND IT REVERSES AN EARLIER DESIGN. The
fragments used to be shared, so shipping a protocol was ONE edit that fanned out to every
capability version through the floor. It is now one edit PER CAPABILITY VERSION, and the
same protocol declaration exists in N places that CAN SILENTLY DISAGREE — the render does
not compare them and cannot, because divergence is now a legal, intended state. What it buys
is that one version's offering is readable at a glance and independently changeable. The
full statement of the cost is in the header of each catalog/<ver>/core.yaml, which is where
the next person editing a version will actually be looking.

DIRECTION IS protocol -> BCCE, because that is how releases actually happen: a protocol
shipped after a BCCE GA can declare its floor, whereas a BCCE GA shipped first cannot
enumerate protocols that do not exist yet. ⚠️ NOTE what requiresBcce now means: the
directory decides WHICH CAPABILITY VERSION gets a unit, so the floor's remaining job is the
GA-vs-HF axis WITHIN that version — it is compared only against that version's own
core.bcce[] ordinals. See catalog/<ver>/core.yaml.

THE HF REPRESENTATION, AND WHY IT IS SAFE. A version string is always clean 3-segment
numeric; an HF/EB is an INTEGER `hotfix` ordinal beside it. The display form
"1.8.0-HF-001" is DERIVED by cat.display and is a label and a map key only.

    ord = (((maj*1000)+min)*1000+patch)*1000 + hotfix
    1.8.0 = 1008000000   ·   1.8.0-HF-001 = 1008000001

So an HF sorts ABOVE its GA — what a human means, and the exact opposite of Go
x/mod/semver and npm semver, which both rank it BELOW. That divergence is safe only
because the derived string never reaches a comparator: cat.ord sees integers, and the
semver firewall keeps hyphens out of every field that a real semver comparator reads.
The instant the derived string leaks into a semver comparison it is a live bug — MEASURED,
semverGte("1.8.0","1.8.0-HF-001") === true, i.e. plain GA satisfies a requirement for the
hotfix.

WHY EVERY CHECK IS A `fail` AND NOT A TEST. The defect class this replaces produces a
confident wrong answer rather than an error: a forgotten minHotfix silently widens a floor,
a typo'd serviceImageTags key silently no-ops, a floor typo makes a protocol vanish at
exit 0. A render that stops is worth far more than one that quietly ships the wrong thing,
and the chart already used render-time fails (bcce.yaml), so this is the house pattern.
*/}}

{{/* Reject anything that is not clean 3-segment numeric semver, and echo it back. */}}
{{- define "cat.clean" -}}
{{- $v := .v -}}{{- $where := .where -}}
{{- if not (kindIs "string" $v) -}}
{{- fail (printf "BCCE-6009 %s: version must be a quoted string, got %s (%v) — an unquoted 1.8 is a FLOAT in YAML and loses the third segment" $where (kindOf $v) $v) -}}
{{- end -}}
{{- $p := splitList "." $v -}}
{{- if ne (len $p) 3 -}}
{{- fail (printf "BCCE-6009 %s: version %q must be exactly three numeric segments; HF/EB ordinals go in the integer `hotfix` field, never in the string" $where $v) -}}
{{- end -}}
{{- $c := printf "%d.%d.%d" (atoi (index $p 0)) (atoi (index $p 1)) (atoi (index $p 2)) -}}
{{- if ne $v $c -}}
{{- fail (printf "BCCE-6009 %s: version %q is not clean numeric semver (a hyphen/plus/leading zero here is a HARD failure downstream, not a mis-sort)" $where $v) -}}
{{- end -}}
{{- $c -}}
{{- end -}}

{{/* Validate a HELM CHART PIN (chartVersion only). Looser than cat.clean on purpose: this
     value is NOT a capability axis. The recipe pulls the umbrella chart by EXACT version
     (recipes/bcce/<ver>/recipe.yaml helmCharts[0].version = .ver.chartVersion), so a
     prerelease resolves against ChartMuseum; it is never Atoi-parsed and never range-matched
     inside this chart. The numeric MAJOR.MINOR.PATCH core is still enforced so the pin stays
     a real chart version; an optional -prerelease/+build suffix is allowed. Echoes it back.
     ⚠️ If any OUT-OF-REPO consumer (the CP wizard/orchestrator) resolves this pin via a
     semver RANGE, a prerelease will not match there — keep the pin clean numeric in that
     case. Verified in-repo: the recipe pull is exact. */}}
{{- define "cat.chartver" -}}
{{- $v := .v -}}{{- $where := .where -}}
{{- if not (kindIs "string" $v) -}}
{{- fail (printf "BCCE-6009 %s: chartVersion must be a quoted string, got %s (%v) — an unquoted 1.8 is a FLOAT in YAML and loses the third segment" $where (kindOf $v) $v) -}}
{{- end -}}
{{- if not (regexMatch `^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$` $v) -}}
{{- fail (printf "BCCE-6009 %s: chartVersion %q must be MAJOR.MINOR.PATCH numeric with an optional -prerelease/+build suffix (e.g. 1.8.0 or 1.8.0-alpha.1)" $where $v) -}}
{{- end -}}
{{- $v -}}
{{- end -}}

{{/* Integer ordinal. The only ordering primitive in the design. */}}
{{- define "cat.ord" -}}
{{- $c := include "cat.clean" (dict "v" .version "where" (default "catalog" .where)) -}}
{{- $p := splitList "." $c -}}
{{- add (mul (add (mul (add (mul (atoi (index $p 0)) 1000) (atoi (index $p 1))) 1000) (atoi (index $p 2))) 1000) (int (default 0 .hotfix)) -}}
{{- end -}}

{{/* Display form. GA -> "1.8.0"; HF -> "1.8.0-HF-001"; EB -> "1.8.0-EB-007". DERIVED,
     display only.
     THE SPELLING IS RATIFIED (BCCE-6199, D7): <version>-<TYPE>-<NNN>, TYPE uppercase and
     taken from the entry's own `type`, ordinal zero-padded to 3. It matches the one shipped
     buildpack template, and it is the string the wizard, the catalog and the stored recipe
     all carry.
     ⚠️ THE BUILDPACK DOES NOT SPEAK IT, so never match this string against an image tag.
     For one and the same build it emits three other spellings — metadata.json.hf
     `RELEASE_VERSION-HF-003` (ordinal hardcoded, not substituted), build-hf-image.sh
     `HOTFIX=hf3`, `VBUILD_NUM="V16-HF3"` — and the protocol-image-builder README documents a
     fourth vocabulary (base|eb|hotfix). The tag is carried verbatim in `imageTag`, which is
     opaque and never parsed; this string is derived from `version` + `hotfix` + `type` only.
     THE DESIGN IS STILL INSULATED FROM THE SPELLING: only this one line renders it and no
     stored data changes, so ratifying a different convention stays a one-line edit here. */}}
{{- define "cat.display" -}}
{{- $hf := int (default 0 .hotfix) -}}
{{- if eq $hf 0 -}}{{ .version }}{{- else -}}{{ printf "%s-%s-%03d" .version (default "HF" .type) $hf }}{{- end -}}
{{- end -}}

{{/* Load and validate one capability version's core.yaml. THE DIRECTORY NAME IS THE
     CAPABILITY VERSION, so this is also where "does catalog/<ver>/ exist at all?" is
     answered — .Files.Get returns "" for a missing path, which would otherwise sail on as
     an empty map and render a catalog with no bcce entries. */}}
{{- define "bc-recipes.core" -}}
{{- $ := .root -}}{{- $ver := .ver -}}
{{- $path := printf "catalog/%s/core.yaml" $ver -}}
{{- $raw := $.Files.Get $path -}}
{{- if not $raw -}}
{{- fail (printf "BCCE-6009: %s is missing or empty — every capability version needs its own catalog directory (core.yaml + protocols/ + services/ + components/). The per-version data is NOT in values.yaml any more" $path) -}}
{{- end -}}
{{- $core := $raw | fromYaml -}}
{{- if not $core.chartVersion -}}
{{- fail (printf "BCCE-6009: %s has no chartVersion — it pins the bcce umbrella chart the recipe installs" $path) -}}
{{- end -}}
{{- /* The helper utility (bcce-helper-utility) runs as an init container in front of EVERY
       service, and it is versioned independently of bcce[].imageTag — so nothing else in this
       file can stand in for it. It used to be hardcoded in the umbrella values.yaml, reachable
       by no tag mechanism, and a stale pin cost a live provision on 2026-08-27 (the pinned
       image existed only in the local kind registry; the DP pulls from JFrog). The umbrella now
       ships an EMPTY default, so an absent key here is not a fallback — it is a provision that
       dies at init. Fail the render instead: a new capability version cannot forget it. */ -}}
{{- if not $core.helperImageTag -}}
{{- fail (printf "BCCE-6009: %s has no helperImageTag — it supplies global.helperImages.helperUtility.tag, the init-container helper image every service waits on. It is NOT covered by imageTag (the helper is built separately, on the product MINOR, and is not in service-image-builder/images.txt) and the umbrella chart has no default, so omitting it renders `bcce-helper-utility:` and the provision fails at init" $path) -}}
{{- end -}}
{{- $core | toYaml -}}
{{- end -}}

{{/* ── THE SEMVER FIREWALL ───────────────────────────────────────────────────────────────
     Every field below is read by a REAL semver comparator, so none of them may ever carry
     an HF suffix. This is not a mis-sort risk, it is a disappearance risk:
       capabilityVersion (the catalog/<ver>/ and recipes/bcce/<ver>/ directory names,
         latestVersion, unsupportedVersions[]) is parsed segment-by-segment with
         strconv.Atoi into a Postgres integer[]. MEASURED: strconv.Atoi("0-HF-001") ->
         invalid syntax (capabilityinstances.go:1690 / versions.go:368). Inside
         GetCapabilitiesPackage that error goes to the error channel and BCCE VANISHES from
         /v1/capabilities-metadata.
     chartVersion is NOT in this firewall — it is a Helm chart PIN, not a capability axis.
     The recipe pulls the umbrella by EXACT version (recipe.yaml helmCharts[0].version =
     .ver.chartVersion), so a prerelease resolves against ChartMuseum. It is validated by the
     looser cat.chartver (numeric MAJOR.MINOR.PATCH + optional -prerelease/+build) instead.
     ⚠️ If an out-of-repo consumer ever resolves the pin via a semver RANGE, a prerelease
     stops matching there — keep it clean numeric in that case.
     `+build` metadata is still no rescue for the CAPABILITY axis fields below: rejected by
     Atoi, Go query decoding turns `+` into a space, and it is illegal both as an OCI tag and
     as a k8s label value.
     Only the catalog/ directory names are checked here; bcce.yaml separately asserts that
     the recipes/bcce/ set is IDENTICAL to this one, so both sets are covered.
     Called for its side effects; the returned string is discarded. */}}
{{- define "bc-recipes.semver-firewall" -}}
{{- $ := .root -}}
{{- $_ := include "cat.clean" (dict "v" $.Values.capabilities.bcce.latestVersion "where" "capabilities.bcce.latestVersion") -}}
{{- range $u := $.Values.capabilities.bcce.unsupportedVersions -}}
{{- $_ := include "cat.clean" (dict "v" $u "where" "capabilities.bcce.unsupportedVersions[]") -}}
{{- end -}}
{{- range $path, $_x := $.Files.Glob "catalog/*/core.yaml" -}}
{{- $k := base (dir $path) -}}
{{- $_ := include "cat.clean" (dict "v" $k "where" (printf "capability version directory catalog/%s" $k)) -}}
{{- $core := include "bc-recipes.core" (dict "root" $ "ver" $k) | fromYaml -}}
{{- $_ := include "cat.chartver" (dict "v" $core.chartVersion "where" (printf "%s chartVersion" $path)) -}}
{{- end -}}
{{- end -}}

{{/* Emit one capability version's catalog.json.
     Args: ver (capability version string), vv (that version's parsed catalog/<ver>/core.yaml),
     root ($). */}}
{{- define "bc-recipes.catalog" -}}
{{- $ver := .ver }}{{- $vv := .vv }}{{- $ := .root }}
{{- /* The EDI switch, "true"/"false", read by the fragment loop below. */ -}}
{{- $ediOn := include "bc-recipes.ediEnabled" $ }}

{{- /* The umbrella subchart allow-list for serviceImageTags. PER CAPABILITY VERSION,
       because capability versions genuinely differ in the subcharts they carry. THE
       MEASUREMENT THE DESIGN WAS ARGUED FROM, now HISTORY: the 1.7.1 umbrella
       (bcce/build/deployment/helm/charts/) carried bcce-aus, auditsafe-ds and auditsafe-ws
       as image-bearing subcharts; the 1.8.0 tree (workdir180 .../helm/bcce/charts/) does
       not. bcce-common is excluded on both: it is `type: library` with no values.yaml and
       no image. A single shared list would accept `bcce-aus` on 1.8.0 and silently no-op,
       which is precisely the failure this guard exists to stop.

       ⚠️ THERE IS DELIBERATELY NO DEFAULT, AND AUTHORING `subcharts` IS MANDATORY.
       BCCE-6322 REMOVED the default that used to wrap the $subcharts assignment below. It
       was the 1.7.x set, left behind when that capability version was deleted from this
       chart in the same ticket, so it had become a fossil describing a product line this
       chart no longer carries. It was NOT merely unused — MEASURED on the pre-change tree, a capability
       version authored without `subcharts` inherited that list and the T5 guard below then
       ACCEPTED `bcce-aus`, rendering at exit 0 while the override silently no-ops. That is
       the exact failure named in the paragraph above, reintroduced by the very mechanism
       meant to prevent it.
       Repointing the default at a newer set was considered and REJECTED: any baked-in list
       is right for the version it was copied from and wrong for some later one, so it moves
       the same trap one version forward rather than removing it. The authoring version is
       the only thing that knows what it carries, so an absent list is made LOUD here rather
       than defaulted — the house pattern stated in this file's header (WHY EVERY CHECK IS A
       `fail` AND NOT A TEST). */ -}}
{{- if not (kindIs "slice" $vv.subcharts) }}
  {{- fail (printf "BCCE-6009 cap %s: catalog/%s/core.yaml declares no usable `subcharts` list (found kind %q, expected a YAML list of subchart names) — every capability version must state its own, and there is deliberately NO default to inherit. Add a `subcharts:` block to catalog/%s/core.yaml naming every IMAGE-BEARING subchart of the bcce umbrella chart this version pins; exclude bcce-common, which is a `type: library` chart with no image. Copying the block out of another version's core.yaml and editing it is the normal way. This list is the universe the serviceImageTags allow-list is derived from, so an inherited one would let an override name a subchart this version does not have — and that override silently no-ops instead of failing" $ver $ver (kindOf $vv.subcharts) $ver) }}
{{- end }}
{{- if not $vv.subcharts }}
  {{- fail (printf "BCCE-6009 cap %s: catalog/%s/core.yaml `subcharts` is an EMPTY list — a capability version must carry at least one image-bearing umbrella subchart. An empty list also empties the serviceImageTags allow-list, so every override key would be rejected as `not an umbrella subchart of this capability version []`" $ver $ver) }}
{{- end }}
{{- $subcharts := $vv.subcharts }}

{{- /* D4 — the serviceImageTags allow-list is DERIVED, not the raw `subcharts` list.
       A subchart that is ALSO a releasing unit on the services/ or components/ axis owns an
       INDEPENDENT VERSION SERIES: it carries its own `imageTag` in its own fragment, and the
       wizard's product stamp loop skips it (applySelectionToRecipe builds
       independentSubcharts from exactly these two axes' `subchart` keys). Naming one in
       serviceImageTags is therefore a silent no-op — the fragment's tag wins and the override
       is never applied — which is the same confident-wrong-answer class the T5 guard below
       exists to stop, just one level deeper.
       MEASURED on 1.8.0: 8 subcharts, of which `fsrest` and `bcce-pmp` are independent,
       so 8 - 2 = 6 legal keys. (1.7.1, removed by BCCE-6322, had 11 - 2 = 9.)
       Derived rather than hand-authored so a new services/ or components/ fragment removes
       its own key from the allow-list without a second edit anyone can forget. */ -}}
{{- /* Built from every fragment, gated or not, so the allow-list does not change with the EDI switch. */ -}}
{{- $independent := dict }}
{{- range $axis := (list "services" "components") }}
  {{- range $path, $_x := $.Files.Glob (printf "catalog/%s/%s/*.yaml" $ver $axis) }}
    {{- $f := $.Files.Get $path | fromYaml }}
    {{- if $f.subchart }}{{- $_ := set $independent $f.subchart $path }}{{- end }}
  {{- end }}
{{- end }}
{{- $legalTagKeys := list }}
{{- range $s := $subcharts }}{{- if not (hasKey $independent $s) }}{{- $legalTagKeys = append $legalTagKeys $s }}{{- end }}{{- end }}

{{- /* 1. BCCE product entries. BCCE-core owned, authored in catalog/<ver>/core.yaml. */ -}}
{{- if not $vv.bcce }}
  {{- fail (printf "BCCE-6009 cap %s: catalog/%s/core.yaml declares no `bcce` list — a capability version must offer at least one BCCE product version. (This key was `core.bcce` while it lived in values.yaml; it is now top-level in core.yaml.)" $ver $ver) }}
{{- end }}
{{- $bcce := list }}
{{- $bDefaults := 0 }}
{{- range $b := $vv.bcce }}
  {{- $hf := int (default 0 $b.hotfix) }}
  {{- $ty := default "GA" $b.type }}
  {{- if and (gt $hf 0) (eq $ty "GA") }}{{- fail (printf "BCCE-6009 cap %s: bcce %s has hotfix %d but type GA" $ver $b.version $hf) }}{{- end }}
  {{- if and (eq $hf 0) (ne $ty "GA") }}{{- fail (printf "BCCE-6009 cap %s: bcce %s has type %s but hotfix 0 — an HF/EB needs a non-zero ordinal" $ver $b.version $ty) }}{{- end }}
  {{- if not (has $ty (list "GA" "HF" "EB")) }}{{- fail (printf "BCCE-6009 cap %s: bcce %s has type %q — must be GA, HF or EB (EB = Engineering Build)" $ver $b.version $ty) }}{{- end }}
  {{- if not $b.imageTag }}{{- fail (printf "BCCE-6009 cap %s: bcce %s has no imageTag" $ver $b.version) }}{{- end }}
  {{- /* An authored-but-EMPTY helperImageTag would fall through to the core value and look
         like it had been honoured — the silent-no-op class this file exists to stop. Absent
         is the normal case and is NOT an error; empty is. */ -}}
  {{- if and (hasKey $b "helperImageTag") (not $b.helperImageTag) }}{{- fail (printf "BCCE-6009 cap %s: bcce %s has an EMPTY helperImageTag — omit the key entirely to inherit catalog/%s/core.yaml's top-level helperImageTag, or give it a real tag. An empty value would silently inherit while reading as an override" $ver $b.version $ver) }}{{- end }}
  {{- /* T5 — the flaw every candidate design missed: a typo'd, disabled-subchart or
         INDEPENDENT-SERIES override key silently no-ops, and the pod then runs the GA tag
         while the catalog, the UI and the stored recipe all claim the HF. Now a render
         failure, with the independent-series case named separately because its fix is
         different: a typo is corrected here, but an independent series is bumped in its own
         fragment, and the message says which file that is. */ -}}
  {{- range $k, $t := (default (dict) $b.serviceImageTags) }}
    {{- if hasKey $independent $k }}
      {{- fail (printf "BCCE-6009 cap %s: bcce %s serviceImageTags key %q is an INDEPENDENT-SERIES subchart — it carries its own imageTag in %s and is skipped by the product stamp loop. Legal keys for this capability version: %v" $ver $b.version $k (index $independent $k) $legalTagKeys) }}
    {{- else if not (has $k $legalTagKeys) }}
      {{- fail (printf "BCCE-6009 cap %s: bcce %s serviceImageTags key %q is not an umbrella subchart of this capability version %v" $ver $b.version $k $legalTagKeys) }}
    {{- end }}
    {{- if not $t }}{{- fail (printf "BCCE-6009 cap %s: bcce %s serviceImageTags[%q] is empty" $ver $b.version $k) }}{{- end }}
  {{- end }}
  {{- $ord := atoi (include "cat.ord" (dict "version" $b.version "hotfix" $hf "where" (printf "cap %s bcce" $ver))) }}
  {{- $disp := include "cat.display" (dict "version" $b.version "hotfix" $hf "type" $ty) }}
  {{- $e := dict "version" $disp "type" $ty "imageTag" $b.imageTag
                 "displayName" (default (printf "BCCE %s" $disp) $b.displayName) "_ord" $ord }}
  {{- if gt $hf 0 }}{{- $_ := set $e "baseVersion" $b.version }}{{- $_ := set $e "hotfix" $hf }}{{- end }}
  {{- /* D1 — the wizard's pre-selection is AUTHORED here, never computed. Counted below. */ -}}
  {{- if $b.default }}{{- $_ := set $e "default" true }}{{- $bDefaults = add1 $bDefaults }}{{- end }}
  {{- /* SPARSE per-subchart tag overlay for an HF that rebuilds only some images: the
         services it did NOT rebuild stay on this entry's product `imageTag`, which is why a
         GA and its HF legitimately SHARE one product tag and why there is no imageTag
         uniqueness guard on this axis (there is one on the fragment axes below, where the
         opposite is true). The wizard applies it per subchart in
         provision-capability.component.ts (applySelectionToRecipe's stamp loop, BCCE-6199 D5)
         — locate it by symbol, the line numbers drift.
         ⚠️ ORDERING PRECONDITION, SAME SHAPE AS THE ONE ON THE FRAGMENT AXES BELOW: against a
         wizard build that predates BCCE-6199 the stamp loop overwrites image.tag on every
         enabled subchart with the single product-wide tag, so this key is carried and
         IGNORED — the pod runs the product tag while the catalog, the UI and the stored
         recipe all claim the override. DO NOT AUTHOR A REAL HF THAT DEPENDS ON IT UNTIL THAT
         WIZARD BUILD IS DEPLOYED. Nothing in this render can detect that; it is a different
         repo. Emitting the key regardless is deliberate: it is additive, an older wizard
         drops unknown keys, and it lets the catalog side be authored and reviewed first. */ -}}
  {{- if $b.serviceImageTags }}{{- $_ := set $e "serviceImageTags" $b.serviceImageTags }}{{- end }}
  {{- /* PER-ENTRY HELPER IMAGE, RESOLVED. bcce-helper-utility is the INIT CONTAINER every
         service waits on, and it is what performs artifact fetch and supplement delivery —
         so a hotfix to THAT logic has to be expressible without minting a whole new
         capability version. It cannot ride serviceImageTags: that allow-list is derived from
         `subcharts` and the helper is not a subchart, so naming it there is a render failure
         BY DESIGN (see the T5 guard above).
         The authored key is OPTIONAL on an entry; absent means INHERIT the capability
         version's top-level helperImageTag, and that stays the common case — every entry
         authored today relies on it.
         ⚠️ ALWAYS EMITTED, AND ALWAYS THE RESOLVED VALUE, not just when overridden. The
         top-level helperImageTag reaches catalog.json NOWHERE ELSE (MEASURED: it is consumed
         by recipes/bcce/<ver>/recipe.yaml as .ver.helperImageTag and is not among the
         catalog's top-level keys), so a consumer that saw the key only on overriding entries
         would have no fallback to resolve against and would have to re-implement this
         precedence across two data sources. One key, one read, no fallback logic downstream.
         The core value stays MANDATORY — bc-recipes.core still fails without it, because it
         is the fallback every non-overriding entry depends on.
         ⚠️ ORDERING PRECONDITION, SAME SHAPE AS serviceImageTags ABOVE. An entry-level
         override is INERT until the wizard stamps it: recipes/bcce/<ver>/recipe.yaml renders
         global.helperImages.helperUtility.tag from `.ver.helperImageTag` — the CORE value,
         baked at recipe-render time — and MEASURED, that recipe's own comment states the
         wizard leaves the key alone (applySelectionToRecipe writes global.imageTag and each
         enabled subchart's image.tag, and round-trips the rest of `global` untouched). So
         until BCCE-6199's wizard half writes this path, an overriding entry yields a pod on
         the CORE helper while the catalog claims the override. DO NOT AUTHOR A REAL OVERRIDE
         BEFORE THEN. Emitting it now is deliberate, for the same reasons as above. */ -}}
  {{- $_ := set $e "helperImageTag" (default $vv.helperImageTag $b.helperImageTag) }}
  {{- $bcce = append $bcce $e }}
{{- end }}
{{- if not $bcce }}
  {{- fail (printf "BCCE-6009 cap %s: catalog/%s/core.yaml `bcce` is empty — a capability version must offer at least one BCCE product version" $ver $ver) }}
{{- end }}

{{- /* Unique display versions: the wizard resolves a selection with
       find(v => v.version === value), so a duplicate silently shadows. */ -}}
{{- $seen := dict }}
{{- range $b := $bcce }}
  {{- if hasKey $seen $b.version }}{{- fail (printf "BCCE-6009 cap %s: two bcce entries both render as %q — version+hotfix must be unique (the wizard resolves a selection by === on this string)" $ver $b.version) }}{{- end }}
  {{- $_ := set $seen $b.version true }}
{{- end }}

{{- /* D1 (BCCE-6199): `default` is AUTHORED on exactly one entry, and this is the guard that
       enforces it. It replaces an R3 block that COMPUTED the newest entry's default from the
       integer ordinal.
       WHY AUTHORED. Computed-newest means a freshly authored HF or EB silently becomes the
       wizard's pre-selection the moment it lands — an Engineering Build would pre-select
       itself for every new instance. The release owner now says which build is the default
       and the render fails if nobody says, or if two do.
       ⚠️ IF YOU EVER REINTRODUCE A COMPUTED DEFAULT, COMPUTE IT ON THE INTEGER ORDINAL AND
       NEVER ON A SEMVER MAX — MEASURED, Go Max(v1.8.0, v1.8.0-HF-001) = v1.8.0 and npm
       agrees, so any semver max over a mixed GA+HF list returns the GA, which is wrong.
       Counted over the AUTHORED core.bcce[] (there is no floor filter on this axis, so the
       authored list and the emitted list are the same one — unlike the fragment axes). */ -}}
{{- if ne $bDefaults 1 }}
  {{- fail (printf "BCCE-6009 cap %s: catalog/%s/core.yaml `bcce` has %d entries marked `default: true` — exactly one is required (it is the wizard's pre-selection and is no longer computed)" $ver $ver $bDefaults) }}
{{- end }}

{{- /* 2. The independent axes, in ONE PASS: entries, allow-lists and relations together. */ -}}
{{- $axes := dict }}{{- $allow := dict }}
{{- range $b := $bcce }}{{- $_ := set $allow (toString $b._ord) (dict "protocols" (dict) "services" (dict) "components" (dict) "requires" (dict) "requiresService" (dict) "requiresAnyProtocol" (list)) }}{{- end }}
{{- range $axis := (list "protocols" "services" "components") }}
  {{- $acc := list }}
  {{- /* PER-CAPABILITY-VERSION glob. MEASURED: .Files.Glob discovers a nested tree and `*`
         does not cross a `/`, so catalog/1.8.0/protocols/*.yaml matches exactly this
         version's fragments and nothing else; dotted directory names are matched literally.
         This is the line that makes the layout per-version — swap it back to
         catalog/<axis>/*.yaml and the fragments become shared again. */ -}}
  {{- range $path, $_x := $.Files.Glob (printf "catalog/%s/%s/*.yaml" $ver $axis) }}
    {{- $f := $.Files.Get $path | fromYaml }}
    {{- $fid := base $path | trimSuffix ".yaml" }}
    {{- if ne (default "" $f.id) $fid }}{{- fail (printf "BCCE-6009: %s declares id %q — the filename and the id must match, so that one releasing unit is exactly one file" $path (default "" $f.id)) }}{{- end }}
    {{- /* gatedBy: edi = emitted only while the EDI switch is on; a gated fragment is still validated in full. */ -}}
    {{- $emit := true }}
    {{- if hasKey $f "gatedBy" }}
      {{- if not (has $f.gatedBy (list "edi")) }}{{- fail (printf "BCCE: %s declares gatedBy %v — the only recognised value is \"edi\" (gated by global.bcce.edi.enabled). Remove the key for an ungated unit" $path $f.gatedBy) }}{{- end }}
      {{- if ne $ediOn "true" }}{{- $emit = false }}{{- end }}
    {{- end }}
    {{- if not $f.versions }}{{- fail (printf "BCCE-6009: %s declares no versions[]" $path) }}{{- end }}
    {{- /* D1 (BCCE-6199) on the fragment axes. Same rule as the bcce axis above — exactly one
           authored `default: true` per releasing unit — but ⚠️ COUNTED OVER THE AUTHORED
           versions[], NOT over $kept. That is the RATIFIED reading and the difference is
           behavioural, not pedantic: $kept has already had the BCCE floor applied, so a
           legally authored default can be filtered out of it. MEASURED — with core.bcce[]
           holding only the GA and this fragment authoring its default on an HF at
           `minHotfix: 1`, counting over $kept would hard-fail a perfectly legal authoring.
           CONSEQUENCE, STATED: when the authored default IS floor-filtered out, this fragment
           emits ZERO defaults on that BCCE version and the wizard falls back to the first
           ALLOWED version. That is intended. Do NOT add a defensive ">1 in $kept" check —
           $kept is a subset of the authored list, so it is unreachable and dead. */ -}}
    {{- $fDefaults := 0 }}
    {{- range $v := $f.versions }}{{- if $v.default }}{{- $fDefaults = add1 $fDefaults }}{{- end }}{{- end }}
    {{- if ne $fDefaults 1 }}
      {{- fail (printf "BCCE-6009 %s: %d versions marked `default: true` — exactly one version per releasing unit must be marked default (it is the wizard's pre-selection and is no longer computed)" $path $fDefaults) }}
    {{- end }}
    {{- $latestOrd := -1 }}{{- $latestRel := "" }}{{- $kept := list }}
    {{- range $v := $f.versions }}
      {{- $hf := int (default 0 $v.hotfix) }}{{- $ty := default "GA" $v.type }}
      {{- $st := default "released" $v.status }}
      {{- $where := $path }}
      {{- if not (has $st (list "released" "preview" "withdrawn")) }}{{- fail (printf "BCCE-6009 %s: version %s has status %q — must be released, preview or withdrawn" $where $v.version $st) }}{{- end }}
      {{- if not (has $ty (list "GA" "HF" "EB")) }}{{- fail (printf "BCCE-6009 %s: version %s has type %q — must be GA, HF or EB" $where $v.version $ty) }}{{- end }}
      {{- if and (gt $hf 0) (eq $ty "GA") }}{{- fail (printf "BCCE-6009 %s: version %s has hotfix %d but type GA" $where $v.version $hf) }}{{- end }}
      {{- if and (eq $hf 0) (ne $ty "GA") }}{{- fail (printf "BCCE-6009 %s: version %s has type %s but hotfix 0 — an HF/EB needs a non-zero ordinal" $where $v.version $ty) }}{{- end }}
      {{- $ord := atoi (include "cat.ord" (dict "version" $v.version "hotfix" $hf "where" $where)) }}
      {{- if not $v.imageTag }}{{- fail (printf "BCCE-6009 %s: version %s has no imageTag" $where $v.version) }}{{- end }}
      {{- $fl := $v.requiresBcce }}
      {{- if not $fl }}{{- fail (printf "BCCE-6009 %s: version %s has no requiresBcce — every release MUST declare its BCCE floor" $where $v.version) }}{{- end }}
      {{- if not $fl.version }}{{- fail (printf "BCCE-6009 %s: version %s requiresBcce has no `version`" $where $v.version) }}{{- end }}
      {{- /* minHotfix is mandatory even when 0. An omitted one silently WIDENS the floor and
             there is no detection channel for it at all — the sharpest hazard in the model. */ -}}
      {{- if not (hasKey $fl "minHotfix") }}{{- fail (printf "BCCE-6009 %s: version %s requiresBcce must state `minHotfix` EXPLICITLY (use 0 for a GA floor) — omitting it silently widens the floor with no way to detect it" $where $v.version) }}{{- end }}
      {{- $flOrd := atoi (include "cat.ord" (dict "version" $fl.version "hotfix" (int $fl.minHotfix) "where" (printf "%s floor" $where))) }}
      {{- $ceil := 0 }}
      {{- if $fl.belowBcce }}{{- $ceil = atoi (include "cat.ord" (dict "version" $fl.belowBcce "hotfix" 0 "where" (printf "%s ceiling" $where))) }}{{- end }}
      {{- if and (ne $ceil 0) (le $ceil $flOrd) }}{{- fail (printf "BCCE-6009 %s: version %s has belowBcce %s at or under its floor %s — the window is empty and the unit could never be offered" $where $v.version $fl.belowBcce $fl.version) }}{{- end }}
      {{- $disp := include "cat.display" (dict "version" $v.version "hotfix" $hf "type" $ty) }}
      {{- /* R4: latestReleased is the newest RELEASED build regardless of compatibility. It is
             the signal that lets the wizard say "EDI 1.7.0 exists; it needs BCCE 1.8.0-HF-001
             or later" instead of just not showing it. */ -}}
      {{- if eq $st "released" }}{{- if gt $ord $latestOrd }}{{- $latestOrd = $ord }}{{- $latestRel = $disp }}{{- end }}{{- end }}
      {{- $fits := false }}
      {{- range $b := $bcce }}
        {{- if and (ge $b._ord $flOrd) (or (eq $ceil 0) (lt $b._ord $ceil)) }}
          {{- $fits = true }}
          {{- if and $emit (ne $st "withdrawn") }}
            {{- $slot := index $allow (toString $b._ord) }}
            {{- $m := index $slot $axis }}
            {{- /* The DISPLAY string, not the raw version — it has to be the same string the
                   entry below emits as `version`, because the wizard gates the dropdown on
                   exactly this list. With hotfix 0 the two are identical.
                   ⚠️ NAME THE READERS, so the next audit can check them instead of trusting
                   this sentence. MEASURED at BCCE-6199: before that ticket these three axis
                   maps had ZERO readers — grep for compat.protocols / compat.services /
                   compat.components across tp-iapp-bc-webserver returned 0 hits — so this
                   comment described an intention and an out-of-range build was offered and
                   would even be pre-selected.
                   ⚠️ IT IS MADE TRUE BY BCCE-6199's WIZARD HALF, WHICH MAY NOT HAVE LANDED
                   WHEN YOU READ THIS — the chart half ships first by design (O3), so on the
                   chart commit alone this is still forward-looking, not current fact. That
                   half routes version-protocol-selector.component.ts's
                   protocolVersionOptions(), serviceVersionOptions() and
                   componentVersionOptions() through candidates() -> allowedVersions(),
                   indexing compatibility[<selected bcce version>].<axis>[<id>] by EXACT bcce
                   version.
                   RUN THE CONTROL BEFORE RELYING ON IT: grep allowedVersions() in
                   tp-iapp-bc-webserver. Empty means these lists are still dead data and an
                   out-of-range build is still offered — silently, because nothing errors. */ -}}
            {{- $_ := set $m $fid (append (default (list) (index $m $fid)) $disp) }}
            {{- if $v.requiresProtocols }}{{- $_ := set $slot.requires $fid (uniq (concat (default (list) (index $slot.requires $fid)) $v.requiresProtocols)) }}{{- end }}
            {{- if $v.requiresServices }}{{- $_ := set $slot.requiresService $fid (uniq (concat (default (list) (index $slot.requiresService $fid)) $v.requiresServices)) }}{{- end }}
            {{- if $v.requiresAnyProtocol }}{{- $_ := set $slot "requiresAnyProtocol" (uniq (append $slot.requiresAnyProtocol $fid)) }}{{- end }}
          {{- end }}
        {{- end }}
      {{- end }}
      {{- if and $fits (ne $st "withdrawn") }}
        {{- /* THE EMITTED `version` IS THE DISPLAY STRING, mirroring what the BCCE product
               axis above already does, and for the same reason: the wizard resolves a
               selection with find(v => v.version === value), so two entries that render the
               same string silently shadow — the GA deploys while the UI says HF. With
               hotfix 0 (every entry that exists today) $disp == $v.version and this is a
               no-op; see the guard and the ORDERING PRECONDITION below. */ -}}
        {{- $e := dict "version" $disp "type" $ty "imageTag" $v.imageTag "_ord" $ord }}
        {{- /* baseVersion carries the CLEAN NUMERIC version, and it is load-bearing — but NOT
               for the reason this comment used to give, which was measurably false and is the
               source of the "an HF breaks the mount" claim that keeps being repeated.
               ⚠️ MEASURED (BCCE-6199, on the working tree, trunk, bcce-1.7.16.tgz and the
               PINNED bcce-1.8.0-alpha.6.tgz): the image-volume subPath is VERSION-LESS. The
               version reaches (a) `mountPath: /app/artifacts/protocols/<id>-<version>`, a
               directory the mount itself creates, so a display string there does not fail —
               the one runtime consumer of that name is bcce-artifacts-lib.sh's PREFIX-ONLY
               `edihipaa-` glob, which `edihipaa-1.4.0-HF-001` still matches — and (b) the
               STORED CONCRETE RECIPE, which is what the day-2 flow re-reads and what the
               read-only recipe editor shows.
               So what baseVersion buys is a clean numeric version in a values field and a
               coherent day-2 identity. It is NOT what makes the pod start. (The umbrella's
               values.schema.json still documents the old subPath claim — filed separately.) */ -}}
        {{- if gt $hf 0 }}{{- $_ := set $e "hotfix" $hf }}{{- $_ := set $e "baseVersion" $v.version }}{{- end }}
        {{- /* D1 — authored, counted over $f.versions above. Carried through the floor filter
               so a default that survives it reaches the wizard; one that does not, does not. */ -}}
        {{- if $v.default }}{{- $_ := set $e "default" true }}{{- end }}
        {{- if $f.repo }}{{- $_ := set $e "repo" $f.repo }}{{- end }}
        {{- $kept = append $kept $e }}
      {{- end }}
    {{- end }}
    {{- /* Unique display versions within one releasing unit — the protocol-axis counterpart
           of the bcce-axis guard above. Two entries rendering the same string is the
           "confident wrong answer" defect this file exists to prevent: version-protocol-
           selector.component.ts:290 does proto.versions.find(v => v.version === row.version)
           and returns the FIRST match, so a GA and an HF at the same version deploy the GA
           while the UI, the catalog and the stored recipe all say HF. Exit 0, wrong image.
           This is checked over $kept (the list the wizard actually sees), not over the
           authored versions[]: an entry filtered out by its floor cannot shadow anything.

           ⚠️ ORDERING PRECONDITION — READ BEFORE AUTHORING THE FIRST PROTOCOL HF. IT STILL
           HOLDS; ONLY ITS STATED CONSEQUENCE WAS WRONG.
           Emitting the display string is safe TODAY only because every protocol entry has
           hotfix 0, so $disp == $v.version and nothing changes. The moment a protocol entry
           carries hotfix > 0 this axis starts emitting "1.6.1-HF-001".
           ⚠️ WHAT THAT DOES NOT DO — MEASURED (BCCE-6199): it does NOT break the mount. The
           image-volume subPath is version-less on every chart in play including the pinned
           bcce-1.8.0-alpha.6, so the old claim here ("a subPath of opt/tibco/bcce-protocol/
           edi/1.6.1-HF-001, so the pod cannot mount") is false and a "did the pod start?"
           test over it proves nothing.
           WHAT IT ACTUALLY DOES, against a wizard build that predates BCCE-6199:
             - the display string lands in global.protocols[].version and thence into the
               STORED CONCRETE RECIPE and the mountPath, where a clean numeric version is the
               contract (`version: p.baseVersion || p.version` is what restores it);
             - an HF carrying serviceImageTags yields a pod on the product tag while the
               catalog, the UI and the stored recipe all claim the override;
             - an HF-floored unit is offered on a BCCE GA it is not compatible with, because
               the compatibility[].{protocols,services,components} lists below had ZERO
               readers until BCCE-6199 §2.4.3 gated the dropdown on them.
           THE WIZARD CHANGE MUST LAND AND BE DEPLOYED BEFORE THE FIRST HF/EB ENTRY IS
           AUTHORED HERE — tp-iapp-bc-webserver, on a wip/<TICKET> branch off `main`
           (feature/cpbcce is RETIRED). That is a different repo and out of scope for this
           chart; nothing in this render can detect it. */ -}}
    {{- $vseen := dict }}
    {{- range $e := $kept }}
      {{- if hasKey $vseen $e.version }}{{- fail (printf "BCCE-6009 %s: two versions both render as %q — version+hotfix must be unique per releasing unit (the wizard resolves a selection by === on this string, so a duplicate silently deploys the FIRST entry). A GA and its HF/EB are separate coexisting entries; a duplicate here means two entries share the same version+hotfix pair" $path $e.version) }}{{- end }}
      {{- $_ := set $vseen $e.version true }}
    {{- end }}
    {{- /* §2.2.3b — imageTag UNIQUE within one releasing unit, on the FRAGMENT AXES ONLY.
           The day-2 flow resolves a deployed protocol/component by its imageTag (BCCE-6199
           §2.5.1 makes the tag, not the version string, the identity), so two entries sharing
           a tag cannot be told apart and the lookup silently returns the first — the same
           first-match defect the display-string guard above prevents, one field over.
           A releasing unit is ONE image: a GA and an "HF" on the same tag means the hotfix
           rebuilt nothing.
           ⚠️ SCOPED TO $kept, WHICH IS THE OPPOSITE OF D1's AUTHORED-LIST SCOPE ABOVE, AND
           THAT ASYMMETRY IS DELIBERATE. D1 counts authored entries because a legal default
           may be floor-filtered out. This guard protects a RUNTIME lookup, and two entries
           can only be confused if BOTH reach the wizard — an authored-but-filtered entry
           cannot collide with anything.
           ⚠️ AND IT MUST NEVER BE APPLIED TO THE bcce AXIS. There a shared product imageTag
           is legitimate and REQUIRED: the services an HF did not rebuild are stamped with
           exactly that tag, so forcing it to differ would name an image that does not exist.
           That axis is disambiguated by serviceImageTags instead. */ -}}
    {{- $tseen := dict }}
    {{- range $e := $kept }}
      {{- if hasKey $tseen $e.imageTag }}{{- fail (printf "BCCE-6009 %s: versions %q and %q share imageTag %q — a releasing unit is ONE image, so two versions pointing at the same build cannot be told apart by the day-2 seed, which resolves a deployed protocol by its tag" $path (index $tseen $e.imageTag) $e.version $e.imageTag) }}{{- end }}
      {{- $_ := set $tseen $e.imageTag $e.version }}
    {{- end }}
    {{- /* A gated-off fragment is checked above but not appended to the axis. */ -}}
    {{- if and $kept $emit }}
      {{- range $e := $kept }}{{- $_ := unset $e "_ord" }}{{- end }}
      {{- $entry := dict "id" $fid "displayName" $f.displayName "latestReleased" $latestRel "versions" $kept }}
      {{- range $k := (list "repo" "subchart" "protocolRepo" "delivery" "optional") }}
        {{- if (index $f $k) }}{{- $_ := set $entry $k (index $f $k) }}{{- end }}
      {{- end }}
      {{- $acc = append $acc $entry }}
    {{- end }}
  {{- end }}
  {{- $_ := set $axes $axis $acc }}
{{- end }}

{{- /* 3. compatibility rows, one per bcce entry, from that SAME single pass. The wizard
       gates on Set.has over these lists — it gains no comparator, which is what sidesteps
       all three broken ones (parseComparableVersion's v.split('-')[0], and Go/npm semver
       both ranking an HF below its GA). */ -}}
{{- $compat := list }}
{{- range $b := $bcce }}
  {{- $slot := index $allow (toString $b._ord) }}
  {{- /* Every requiresProtocols/requiresServices target must be offered on the same BCCE version, so a unit requiring a gated unit must be gated too. */ -}}
  {{- range $fid, $reqs := $slot.requires }}
    {{- range $r := $reqs }}
      {{- if not (hasKey $slot.protocols $r) }}{{- fail (printf "BCCE: capability %s: on BCCE %s, %q requires protocol %q, which this catalog does not offer on that BCCE version (it is missing, floor-filtered, or gated off by the EDI switch). A unit that requires a gated unit must carry the same gatedBy" $ver $b.version $fid $r) }}{{- end }}
    {{- end }}
  {{- end }}
  {{- range $fid, $reqs := $slot.requiresService }}
    {{- range $r := $reqs }}
      {{- if not (hasKey $slot.services $r) }}{{- fail (printf "BCCE: capability %s: on BCCE %s, %q requires service %q, which this catalog does not offer on that BCCE version (it is missing, floor-filtered, or gated off by the EDI switch). A unit that requires a gated unit must carry the same gatedBy" $ver $b.version $fid $r) }}{{- end }}
    {{- end }}
  {{- end }}
  {{- $compat = append $compat (dict "bcceVersion" $b.version
        "protocols" $slot.protocols "services" $slot.services "components" $slot.components
        "requires" $slot.requires "requiresService" $slot.requiresService
        "requiresAnyProtocol" $slot.requiresAnyProtocol) }}
{{- end }}
{{- range $b := $bcce }}{{- $_ := unset $b "_ord" }}{{- end }}

{{- /* The six keys the wizard reads (bcce, protocols, services, components, supplements,
       compatibility) keep their shipped shapes exactly; schemaVersion, capabilityVersion and
       the two delivery-mode keys are additive and MEASURED to be dropped by normalizeCatalog.
       That backward compatibility is load-bearing: it is what keeps a rollback to the standing
       tp-bc-webserver:013 image a safe recovery rather than an outage.

       BCCE-5896 (W3) — WHY supplementDeliveryMode IS EMITTED HERE AND NOT ONLY READ BY THE
       RECIPE. The recipe used to render this key straight from core.yaml, which made it a
       per-VERSION constant. It is now a per-INSTANCE choice: the upload arm needs
       `artifactManager` for its instance while the instance beside it still uses an image. So
       the recipe carries a ${SUPPLEMENT_DELIVERY_MODE} token and the wizard supplies the value.
       Emitting the core.yaml value into the catalog is what stops that move from QUIETLY
       DELETING the per-version knob: the wizard reads it here and sends it back unchanged
       whenever the user is not uploading. A CP on k8s < 1.35 can therefore still default every
       instance's supplements to `initContainer`, which is the whole reason the key exists.
       Leave it in core.yaml; it is read in two places now, not zero.

       BCCE-6322 — protocolDeliveryMode IS EMITTED FOR THE SAME REASON, one ticket later. It
       moved onto the ${PROTOCOL_DELIVERY_MODE} token too, and without this line that move
       would be the quiet deletion the paragraph above describes: the recipe would stop reading
       core.yaml's value and nothing would start, so the operator's per-CP default would reach
       neither the wizard nor the Data Plane and every instance would silently take the
       web-server's own floor. Its default here is `initContainer`, not `imageVolume`, because
       an absent catalog value must degrade to the mode that works on EVERY runtime — imageVolume
       needs k8s >= 1.35 with containerd and fails as CreateContainerError after helm reports
       success where it is unsupported (BCCE-5980). Both core.yaml files declare the key, so
       this default only fires for a capability version authored without it.
       ⚠️ The wizard's normalizeCatalog is an ALLOW-LIST — a key not named there is dropped — so
       adding a key here is half of the change; the other half is in bc-webserver. */ -}}
{{- dict "schemaVersion" 2 "capabilityVersion" $ver "bcce" $bcce
      "protocols" (index $axes "protocols") "services" (index $axes "services")
      "components" (index $axes "components")
      "protocolDeliveryMode" (default "initContainer" $vv.protocolDeliveryMode)
      "supplementDeliveryMode" (default "imageVolume" $vv.supplementDeliveryMode)
      "supplements" (default (list) $vv.supplements) "compatibility" $compat | toPrettyJson -}}
{{- end -}}

{{/* The computed protocol list for one capability version, as a plain count. Used by the
     bcce.yaml empty-protocols guard so that it asks the COMPUTED question, not the authored
     one. Kept here beside the computation it mirrors. */}}
{{- define "bc-recipes.catalog.protocol-count" -}}
{{- len (get (include "bc-recipes.catalog" . | fromJson) "protocols") -}}
{{- end -}}
