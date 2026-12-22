#!/usr/bin/env bash
#ddev-generated
# shellcheck disable=SC2034  # DDEV_MODULE_DEVELOPER_* state is read by the commands that source this file.

# Resolve the Drupal GitLab Templates variants for a module: which variants the
# active .gitlab-ci.yml opts into, and the Drupal core constraint, PHP version
# and stability CI would use for each.
#
# Sourced by commands after init.sh. It reads .gitlab-ci.yml (and the upstream
# variable files, which have the same `variables:` shape) only through
# init.sh's readers:
#
#   # shellcheck source=../../module-developer/lib/ci-versions.sh
#   source /mnt/ddev_config/module-developer/lib/ci-versions.sh
#
# Usage:
#
#   ddev_module_developer_ci_versions_load "${CI_YML}"   # once; CI_YML may be empty
#   ddev_module_developer_ci_versions_rows               # one TSV row per variant
#
# The CORE_* and PHP labels are literals in upstream's
# includes/include.drupalci.hidden-variables.yml, edited by hand by the
# maintainers, so nothing here hard-codes a version: both upstream variable
# files are downloaded for the resolved templates ref and cached in the builds
# volume. What *is* written down here is the shape of the composer variant
# jobs in includes/include.drupalci.main.yml (job names, which variable each
# job sets, the rules that suppress a variant, and which variants have a
# phpstan and a phpunit job), as read at the default-ref
# tag 1.17.7, commit 293f46e0 (December 2026).

# Mount point of the project-scoped builds volume
# (docker-compose.module-developer.yaml). Overridable for testing.
: "${DDEV_MODULE_DEVELOPER_DATA_DIR:=/var/lib/module-developer}"

# ---------------------------------------------------------------------------
# Upstream job shapes (includes/include.drupalci.main.yml @ 293f46e0)
# ---------------------------------------------------------------------------

# Variant names, in the order main.yml defines the composer jobs.
DDEV_MODULE_DEVELOPER_VARIANTS=(current max-php previous-minor previous-major next-minor next-major)

declare -gA _MD_VARIANT_JOB=(
  [current]="composer"
  [max-php]="composer (max PHP version)"
  [previous-minor]="composer (previous minor)"
  [previous-major]="composer (previous major)"
  [next-minor]="composer (next minor)"
  [next-major]="composer (next major)"
)

# The opt-in variable each job's `.opt-in-*-rule` tests.
declare -gA _MD_VARIANT_OPT_IN=(
  [current]="OPT_IN_TEST_CURRENT"
  [max-php]="OPT_IN_TEST_MAX_PHP"
  [previous-minor]="OPT_IN_TEST_PREVIOUS_MINOR"
  [previous-major]="OPT_IN_TEST_PREVIOUS_MAJOR"
  [next-minor]="OPT_IN_TEST_NEXT_MINOR"
  [next-major]="OPT_IN_TEST_NEXT_MAJOR"
)

# The CORE_* variable whose blank value suppresses the variant (the
# `|| $CORE_… == ""` half of its `.opt-in-*-rule`). current and max PHP have
# none; max PHP has `.check-max-php-version-rule` instead.
declare -gA _MD_VARIANT_BLANK_CHECK=(
  [previous-minor]="CORE_PREVIOUS_MINOR"
  [previous-major]="CORE_PREVIOUS_STABLE"
  [next-minor]="CORE_NEXT_MINOR"
  [next-major]="CORE_MAJOR_DEVELOPMENT"
)

# The phpstan and phpunit jobs main.yml defines for each variant (`phpstan
# (next minor)` etc.; plain `phpstan` / `phpunit` for current). Previous minor
# has no phpstan job.
declare -gA _MD_VARIANT_TOOLS=(
  [current]="phpstan phpunit"
  [max-php]="phpstan phpunit"
  [previous-minor]="phpunit"
  [previous-major]="phpstan phpunit"
  [next-minor]="phpstan phpunit"
  [next-major]="phpstan phpunit"
)

# Each composer job's own `variables:` (the ones that affect versions or the
# build), merged with the `.composer-base` ones it extends
# (COMPOSER_NO_INTERACTION; its IGNORE_PROJECT_DRUPAL_CORE_VERSION: 0 is
# overridden by every job). Values are variable *references*, exactly as
# upstream writes them.
_md_template_job_vars() {
  case "$1" in
    current)        printf '%s\t%s\n' DRUPAL_CORE '$CORE_STABLE' ;;
    max-php)        printf '%s\t%s\n' PHP_VERSION '$CORE_PHP_MAX' DRUPAL_CORE '$CORE_STABLE' ;;
    previous-minor) printf '%s\t%s\n' DRUPAL_CORE '$CORE_PREVIOUS_MINOR' ;;
    previous-major) printf '%s\t%s\n' PHP_VERSION '$CORE_PREVIOUS_PHP_MIN' DRUPAL_CORE '$CORE_PREVIOUS_STABLE' ;;
    next-minor)     printf '%s\t%s\n' DRUPAL_CORE '$CORE_NEXT_MINOR' MINIMUM_STABILITY_OVERRIDE 'dev' ;;
    next-major)     printf '%s\t%s\n' PHP_VERSION '$CORE_NEXT_PHP_MIN' DRUPAL_CORE '$CORE_MAJOR_DEVELOPMENT' MINIMUM_STABILITY_OVERRIDE 'dev' ;;
    # The `Drupal CMS` job (not a composer job, and it extends nothing).
    drupal-cms)
      printf '%s\t%s\n' SITE_TEMPLATE '$_DCMS_SITE_TEMPLATE_NAME' SITE_TEMPLATE_VERSION '$_DCMS_SITE_TEMPLATE_VERSION'
      return 0
      ;;
    *)              return 0 ;;
  esac
  printf '%s\t%s\n' IGNORE_PROJECT_DRUPAL_CORE_VERSION 1 COMPOSER_NO_INTERACTION 1
}

# The `Drupal CMS` job (main.yml @ 293f46e0, 1.17.7): not a composer variant
# but one standalone job. From 1.17.7 its script runs the templates'
# scripts/get-dcms-tag.php to choose DCMS_SOURCE (_DRUPAL_CMS_TAG, else
# CMS_STABLE; a `~` value becomes the latest stable Drupal CMS release that
# matches it) and sources drupal_cms's ci/site-templates-ci-test.sh at that
# ref. Templates before 1.17.7 (36d594cc and earlier) instead include
# drupal_cms's site-templates.ci.yml at a pinned tag and run its
# `.cms-site-template-base`. Its rules (both): never unless
# OPT_IN_TEST_DRUPAL_CMS is "1"; `when: always` when _AUTORUN_DRUPAL_CMS
# matches; else `when: manual, allow_failure: true`. No SKIP_* variable, no
# CORE_* check, the default image (PHP_VERSION, so _TARGET_PHP).
_MD_DCMS_JOB="Drupal CMS"
# The drupal_cms files whose steps variants.sh mirrors, and their sha256:
# ci/site-templates-ci-test.sh at tag 2.3.0 (what 1.17.7 resolves to on
# 2026-12-11) and site-templates.ci.yml at tag 2.2.10 (what main.yml
# included at 36d594cc). Both have the same steps in the same order. A
# different file upstream is reported, not followed.
_MD_DCMS_MIRRORED_REF="2.3.0"
_MD_DCMS_MIRRORED_SHA="2936de94ffac016718dc91ad5fb79c5b2df7eaf56b79eac54b1518c4aae92b82"
_MD_DCMS_MIRRORED_INCLUDE_REF="2.2.10"
_MD_DCMS_MIRRORED_INCLUDE_SHA="7938a16803069f59b96b90d1b3658b021da30f93f148ed882138a7c2ef3aa198"

# main.yml's own global `variables:` that the composer jobs inherit.
_md_template_global_vars() {
  printf '%s\t%s\n' PHP_VERSION '$_TARGET_PHP' DRUPAL_CORE '$CORE_STABLE'
}

# Upstream files downloaded per ref, and where they live in the repository.
_MD_UPSTREAM_FILES=(hidden-variables variables)
_md_upstream_path() { printf 'includes/include.drupalci.%s.yml' "$1"; }

# ---------------------------------------------------------------------------
# State filled in by ddev_module_developer_ci_versions_load
# ---------------------------------------------------------------------------

DDEV_MODULE_DEVELOPER_TEMPLATES_REPO=""
DDEV_MODULE_DEVELOPER_TEMPLATES_REF=""
# Where the ref came from: "include: ref:" or "default".
DDEV_MODULE_DEVELOPER_TEMPLATES_REF_SOURCE=""
# Where CI's jobs fetch the templates' scripts and assets (get-file-via-curl.sh):
# _CURL_TEMPLATES_REPO / _CURL_TEMPLATES_REF, else the instance's
# _GITLAB_TEMPLATES_REPO / _REF (project/gitlab_templates, default-ref). Not the
# include's ref. FILES_REF_SOURCE is "_CURL_TEMPLATES_REF" or "default".
DDEV_MODULE_DEVELOPER_FILES_REPO=""
DDEV_MODULE_DEVELOPER_FILES_REF=""
DDEV_MODULE_DEVELOPER_FILES_REF_SOURCE=""
# "_GITLAB_TEMPLATES_REF: main" (etc.) when the file sets variables CI ignores
# in push and merge-request pipelines; blank otherwise.
DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED=""
# downloaded | cached | offline-cache | unavailable
DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS=""
# Epoch seconds the upstream files were fetched (blank when unavailable).
DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT=""
# Why a download failed, or why the cache couldn't be used/written.
DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE=""

declare -gA _MD_UPSTREAM_VARS=()
declare -gA _MD_PROJECT_VARS=()

# ---------------------------------------------------------------------------
# Templates repo and ref
# ---------------------------------------------------------------------------

# Expand a value that is a single variable reference ($NAME or ${NAME}) using
# the active file's top-level variables; print other values unchanged.
_md_deref_ci_var() {
  local file="$1" value="$2" name
  if [[ "${value}" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]]; then
    name="${BASH_REMATCH[1]}"
    ddev_module_developer_ci_var "${file}" "${name}"
  else
    printf '%s' "${value}"
  fi
}

# Resolve the templates repo and ref for the active file the way a push or
# merge-request pipeline on git.drupalcode.org does:
#   1. a literal `ref:` on the gitlab_templates `include:` entry (a `project:`
#      include, or a `remote:` URL of the form …/<repo>/-/raw/<ref>/includes/…)
#   2. default-ref
# The repo resolves the same way (the include's `project:` or remote URL, then
# project/gitlab_templates), so an issue-fork include is downloaded from the
# fork.
#
# _GITLAB_TEMPLATES_REF / _GITLAB_TEMPLATES_REPO set in .gitlab-ci.yml are
# ignored, as upstream's include.drupalci.variables.yml documents: "Only to be
# used in manual, triggered, downstream or scheduled pipelines, otherwise
# ignored due to the priority of global variables". The template's
# `ref: $_GITLAB_TEMPLATES_REF` therefore means default-ref. When the file
# sets either variable, DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED says so.
# Another `$VAR` in the include is expanded from the file's top-level
# variables.
_md_resolve_templates_ref() {
  local file="$1" ref="" repo="" source="" project inc_ref remote value name ignored=""

  for name in _GITLAB_TEMPLATES_REF _GITLAB_TEMPLATES_REPO; do
    value="$(ddev_module_developer_ci_var "${file}" "${name}")"
    [ -z "${value}" ] || ignored+="${ignored:+, }${name}: ${value}"
  done

  while IFS='|' read -r project inc_ref remote; do
    if [ -n "${project}" ]; then
      case "${project}" in
        '$_GITLAB_TEMPLATES_REPO' | '${_GITLAB_TEMPLATES_REPO}') project="" ;;
        */gitlab_templates*) ;;
        *) continue ;;
      esac
      case "${inc_ref}" in
        '$_GITLAB_TEMPLATES_REF' | '${_GITLAB_TEMPLATES_REF}') inc_ref="" ;;
        *) inc_ref="$(_md_deref_ci_var "${file}" "${inc_ref}")" ;;
      esac
    elif [[ "${remote}" =~ /([^/]+/gitlab_templates[^/]*)/-/raw/([^/]+)/includes/ ]]; then
      project="${BASH_REMATCH[1]}"
      inc_ref="${BASH_REMATCH[2]}"
    else
      continue
    fi
    if [ -n "${project}" ] && [ "${project#\$}" = "${project}" ]; then
      repo="${project}"
    fi
    if [ -n "${inc_ref}" ] && [ "${inc_ref#\$}" = "${inc_ref}" ]; then
      ref="${inc_ref}"
      source="include: ref:"
    fi
    break
  done < <(ddev_module_developer_ci_includes "${file}")

  DDEV_MODULE_DEVELOPER_TEMPLATES_REPO="${repo:-project/gitlab_templates}"
  DDEV_MODULE_DEVELOPER_TEMPLATES_REF="${ref:-default-ref}"
  DDEV_MODULE_DEVELOPER_TEMPLATES_REF_SOURCE="${source:-default}"
  DDEV_MODULE_DEVELOPER_TEMPLATES_IGNORED="${ignored}"
  _md_resolve_files_ref "${file}"
}

# Resolve where CI's jobs fetch scripts and assets: main.yml's
# `.calculate-gitlab-ref` takes _CURL_TEMPLATES_REPO / _CURL_TEMPLATES_REF and
# falls back to _GITLAB_TEMPLATES_REPO / _GITLAB_TEMPLATES_REF, which a push or
# merge-request pipeline takes from the instance (see _md_resolve_templates_ref).
# Upstream's docs/info/templates-version.md tells a project that pins the
# include's `ref:` to set _CURL_TEMPLATES_REF to the same value. Only the
# file's top-level variables are read; a single `$VAR` is expanded from them,
# and `$_GITLAB_TEMPLATES_*` means the default.
_md_resolve_files_ref() {
  local file="$1" name raw value repo="" ref=""
  for name in _CURL_TEMPLATES_REPO _CURL_TEMPLATES_REF; do
    raw="$(ddev_module_developer_ci_var "${file}" "${name}")"
    case "${raw}" in
      '$_GITLAB_TEMPLATES_'* | '${_GITLAB_TEMPLATES_'*) value="" ;;
      *) value="$(_md_deref_ci_var "${file}" "${raw}")" ;;
    esac
    [ "${value#\$}" = "${value}" ] || value=""
    case "${name}" in
      *REPO) repo="${value}" ;;
      *REF) ref="${value}" ;;
    esac
  done
  DDEV_MODULE_DEVELOPER_FILES_REPO="${repo:-project/gitlab_templates}"
  DDEV_MODULE_DEVELOPER_FILES_REF="${ref:-default-ref}"
  DDEV_MODULE_DEVELOPER_FILES_REF_SOURCE="default"
  [ -z "${ref}" ] || DDEV_MODULE_DEVELOPER_FILES_REF_SOURCE="_CURL_TEMPLATES_REF"
}

# Print a note when the include pins a ref but scripts and assets still come
# from another one (no _CURL_TEMPLATES_REF), as upstream's docs warn; nothing
# otherwise.
ddev_module_developer_ci_versions_files_note() {
  local pinned="${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}" from="${DDEV_MODULE_DEVELOPER_FILES_REF}" vars="_CURL_TEMPLATES_REF is"
  [ "${DDEV_MODULE_DEVELOPER_TEMPLATES_REF_SOURCE}" != "default" ] || return 0
  [ "${DDEV_MODULE_DEVELOPER_FILES_REF_SOURCE}" = "default" ] || return 0
  if [ "${DDEV_MODULE_DEVELOPER_FILES_REPO}" != "${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}" ]; then
    pinned="${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO} @ ${pinned}"
    from="${DDEV_MODULE_DEVELOPER_FILES_REPO} @ ${from}"
    vars="_CURL_TEMPLATES_REPO and _CURL_TEMPLATES_REF are"
  elif [ "${from}" = "${pinned}" ]; then
    return 0
  fi
  printf "the include pins %s, but CI's jobs fetch scripts and assets from %s unless %s set too (upstream's docs say to set them to the same values)" \
    "${pinned}" "${from}" "${vars}"
}

# ---------------------------------------------------------------------------
# Download and cache
# ---------------------------------------------------------------------------

# Cache TTL in hours (MODULE_DEVELOPER_UPSTREAM_CACHE_TTL, default 24). 0 means
# download on every run (the cache is then only an offline fallback).
_md_cache_ttl_seconds() {
  local hours="${MODULE_DEVELOPER_UPSTREAM_CACHE_TTL:-24}"
  [[ "${hours}" =~ ^[0-9]+$ ]] || hours=24
  echo $(( hours * 3600 ))
}

_md_cache_dir() {
  _md_cache_key_dir "${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}" "${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}"
}

# The cache directory for scripts and assets (see _md_resolve_files_ref). The
# same as _md_cache_dir unless the two refs differ.
_md_files_cache_dir() {
  _md_cache_key_dir "${DDEV_MODULE_DEVELOPER_FILES_REPO}" "${DDEV_MODULE_DEVELOPER_FILES_REF}"
}

_md_cache_key_dir() {
  # One directory per repo and ref; "/" in either becomes "--".
  local key="${1//\//--}@${2//\//--}"
  printf '%s/cache/upstream/%s' "${DDEV_MODULE_DEVELOPER_DATA_DIR}" "${key}"
}

_md_cache_complete() {
  local dir="$1" name
  [ -f "${dir}/fetched-at" ] || return 1
  for name in "${_MD_UPSTREAM_FILES[@]}"; do
    [ -f "${dir}/${name}.yml" ] || return 1
  done
}

# Download one file of the templates repository (<path> relative to the
# repository root) to <dest>: includes/… at the include's repo and ref, as
# GitLab includes them; anything else (scripts/…, assets/…) where CI's
# get-file-via-curl.sh fetches it (see _md_resolve_files_ref). Prints the
# error on failure.
# MODULE_DEVELOPER_TEMPLATES_BASE_URL (test-only; may be file://) replaces
# https://git.drupalcode.org.
_md_download_file() {
  local path="$1" dest="$2" base url err
  base="${MODULE_DEVELOPER_TEMPLATES_BASE_URL:-https://git.drupalcode.org}"
  base="${base%/}"
  case "${path}" in
    includes/*) url="${base}/${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}/-/raw/${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}/${path}" ;;
    *) url="${base}/${DDEV_MODULE_DEVELOPER_FILES_REPO}/-/raw/${DDEV_MODULE_DEVELOPER_FILES_REF}/${path}" ;;
  esac
  if ! err="$(curl -fsSL --connect-timeout "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:-5}" \
      --max-time "${DDEV_MODULE_DEVELOPER_MAX_TIME:-30}" -o "${dest}" "${url}" 2>&1)"; then
    printf 'could not download %s: %s' "${url}" "${err##*curl: }"
    return 1
  fi
  _MD_LAST_URL="${url}"
}

# Download the upstream files for the resolved ref into <dir>. Prints the
# first error on failure.
_md_download_upstream() {
  local dir="$1" name url
  for name in "${_MD_UPSTREAM_FILES[@]}"; do
    _md_download_file "$(_md_upstream_path "${name}")" "${dir}/${name}.yml" || return 1
    url="${_MD_LAST_URL}"
    if ! yq 'true' "${dir}/${name}.yml" >/dev/null 2>&1; then
      printf '%s is not valid YAML' "${url}"
      return 1
    fi
  done
}

# Read the upstream files in <dir> into _MD_UPSTREAM_VARS. hidden-variables.yml
# first, then variables.yml, as upstream's include order has it.
_md_read_upstream() {
  local dir="$1" name key value
  for name in "${_MD_UPSTREAM_FILES[@]}"; do
    while IFS=$'\t' read -r key value; do
      _MD_UPSTREAM_VARS["${key}"]="${value}"
    done < <(ddev_module_developer_ci_vars "${dir}/${name}.yml")
  done
}

# Fill _MD_UPSTREAM_VARS from the cache or a fresh download, and set
# DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS / _FETCHED_AT / _NOTE.
_md_load_upstream() {
  local cache now ttl fetched tmp err
  cache="$(_md_cache_dir)"
  now="$(date +%s)"
  ttl="$(_md_cache_ttl_seconds)"

  if _md_cache_complete "${cache}"; then
    fetched="$(cat "${cache}/fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    if [ "${ttl}" -gt 0 ] && [ $(( now - fetched )) -lt "${ttl}" ]; then
      _md_read_upstream "${cache}"
      DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="cached"
      DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT="${fetched}"
      return 0
    fi
  fi

  tmp="$(mktemp -d)"
  if err="$(_md_download_upstream "${tmp}")"; then
    _md_read_upstream "${tmp}"
    DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="downloaded"
    DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT="${now}"
    if [ ! -d "${DDEV_MODULE_DEVELOPER_DATA_DIR}" ]; then
      DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE="not cached: the builds volume isn't mounted at ${DDEV_MODULE_DEVELOPER_DATA_DIR} (run 'ddev restart')"
    elif mkdir -p "${cache}" 2>/dev/null \
        && cp "${tmp}"/*.yml "${cache}/" 2>/dev/null \
        && echo "${now}" > "${cache}/fetched-at" 2>/dev/null; then
      :
    else
      DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE="not cached: ${DDEV_MODULE_DEVELOPER_DATA_DIR} isn't writable (see TROUBLESHOOTING.md)"
    fi
    rm -rf "${tmp}"
    return 0
  fi
  rm -rf "${tmp}"

  DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE="${err}"
  if _md_cache_complete "${cache}"; then
    fetched="$(cat "${cache}/fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    _md_read_upstream "${cache}"
    DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="offline-cache"
    DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT="${fetched}"
  else
    DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS="unavailable"
    DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT=""
  fi
}

# ---------------------------------------------------------------------------
# Upstream build scripts (variant builds)
# ---------------------------------------------------------------------------

# The scripts the composer job downloads with get-file-via-curl.sh.
_MD_UPSTREAM_SCRIPTS=(expand_composer_json.php symlink_project.php)

# downloaded | cached | offline-cache | unavailable
DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS=""
DDEV_MODULE_DEVELOPER_SCRIPTS_NOTE=""
# Directory holding the scripts (in the cache, or a temporary one when the
# volume can't be written). Blank when unavailable.
DDEV_MODULE_DEVELOPER_SCRIPTS_DIR=""

# Print the cache directory for the upstream scripts (see _md_resolve_files_ref).
ddev_module_developer_ci_versions_scripts_cache_dir() {
  printf '%s/scripts' "$(_md_files_cache_dir)"
}

# Fetch scripts/expand_composer_json.php and scripts/symlink_project.php from
# where CI fetches them (see _md_resolve_files_ref) (call after ddev_module_developer_ci_versions_load),
# with the same cache, TTL and offline fallback as the variable files. Sets
# DDEV_MODULE_DEVELOPER_SCRIPTS_DIR / _STATUS / _NOTE. Returns 1 when neither
# a download nor the cache has them.
#
# When the volume isn't writable the scripts are left in a temporary
# directory, whose path DDEV_MODULE_DEVELOPER_SCRIPTS_TMP holds; the caller
# removes it.
#
# Usage: ddev_module_developer_ci_versions_scripts
ddev_module_developer_ci_versions_scripts() {
  local cache now ttl fetched tmp err="" name complete=1
  cache="$(ddev_module_developer_ci_versions_scripts_cache_dir)"
  now="$(date +%s)"
  ttl="$(_md_cache_ttl_seconds)"
  DDEV_MODULE_DEVELOPER_SCRIPTS_NOTE=""
  DDEV_MODULE_DEVELOPER_SCRIPTS_TMP=""

  for name in "${_MD_UPSTREAM_SCRIPTS[@]}" fetched-at; do
    [ -s "${cache}/${name}" ] || complete=""
  done
  if [ -n "${complete}" ]; then
    fetched="$(cat "${cache}/fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    if [ "${ttl}" -gt 0 ] && [ $(( now - fetched )) -lt "${ttl}" ]; then
      DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${cache}"
      DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS="cached"
      return 0
    fi
  fi

  tmp="$(mktemp -d)"
  for name in "${_MD_UPSTREAM_SCRIPTS[@]}"; do
    if ! err="$(_md_download_file "scripts/${name}" "${tmp}/${name}")"; then
      break
    fi
    if ! grep -q '<?php' "${tmp}/${name}" 2>/dev/null; then
      err="${_MD_LAST_URL:-scripts/${name}} is not a PHP script"
      break
    fi
    err=""
  done

  if [ -z "${err}" ]; then
    DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS="downloaded"
    if mkdir -p "${cache}" 2>/dev/null \
        && cp "${tmp}"/*.php "${cache}/" 2>/dev/null \
        && echo "${now}" > "${cache}/fetched-at" 2>/dev/null; then
      rm -rf "${tmp}"
      DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${cache}"
    else
      DDEV_MODULE_DEVELOPER_SCRIPTS_NOTE="not cached: ${DDEV_MODULE_DEVELOPER_DATA_DIR} isn't writable (see TROUBLESHOOTING.md)"
      DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${tmp}"
      DDEV_MODULE_DEVELOPER_SCRIPTS_TMP="${tmp}"
    fi
    return 0
  fi
  rm -rf "${tmp}"

  DDEV_MODULE_DEVELOPER_SCRIPTS_NOTE="${err}"
  if [ -n "${complete}" ]; then
    DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${cache}"
    DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS="offline-cache"
    return 0
  fi
  DDEV_MODULE_DEVELOPER_SCRIPTS_DIR=""
  DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS="unavailable"
  return 1
}

# Print the path of the templates' assets/<name> (see
# ddev_module_developer_ci_file). Returns 1 when there is none, including when
# the cache isn't writable.
#
# Usage: ddev_module_developer_ci_asset <name>
ddev_module_developer_ci_asset() {
  ddev_module_developer_ci_file "assets/$1"
}

# Whether a downloaded upstream file looks like what it should be, so an error
# page is never used or cached: a .php file has `<?php`, a .json file parses,
# a .yml file parses, anything else isn't empty.
_md_upstream_file_ok() {
  [ -s "$2" ] || return 1
  case "$1" in
    *.php) grep -q '<?php' "$2" ;;
    *.json) jq empty "$2" >/dev/null 2>&1 ;;
    *.yml) yq 'true' "$2" >/dev/null 2>&1 ;;
  esac
}

# Fetch the templates' <path> (assets/…, scripts/…) from where CI's
# get-file-via-curl.sh fetches it (see _md_resolve_files_ref), or an
# includes/… file from where GitLab includes it (the include's repo and ref,
# cached with the variable files): the cached copy at <cache>/<path> while it is
# fresh (MODULE_DEVELOPER_UPSTREAM_CACHE_TTL), else a download into the cache,
# else (offline) the cached copy whatever its age. Call after
# ddev_module_developer_ci_versions_load (or _ensure).
#
# Without <dest>, prints the cached file's path; returns 1 when there is none,
# including when the cache isn't writable. With <dest>, copies the file there,
# downloading it straight there when the cache can't be written; returns 1,
# with the reason on stderr, when neither works.
#
# Usage: ddev_module_developer_ci_file <path> [<dest>]
ddev_module_developer_ci_file() {
  local path="$1" dest="${2:-}" file now ttl fetched tmp err=""
  case "${path}" in
    includes/*) file="$(_md_cache_dir)/${path}" ;;
    *) file="$(_md_files_cache_dir)/${path}" ;;
  esac
  now="$(date +%s)"
  ttl="$(_md_cache_ttl_seconds)"
  if [ -s "${file}" ]; then
    fetched="$(cat "${file}.fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    if [ "${ttl}" -gt 0 ] && [ $(( now - fetched )) -lt "${ttl}" ]; then
      _md_ci_file_out "${file}" "${dest}"
      return
    fi
  fi
  tmp="$(mktemp)"
  if err="$(_md_download_file "${path}" "${tmp}")"; then
    _md_upstream_file_ok "${path}" "${tmp}" || err="${_MD_LAST_URL:-${path}} isn't a usable ${path##*/}"
  fi
  if [ -z "${err}" ] && mkdir -p "$(dirname "${file}")" 2>/dev/null && cp "${tmp}" "${file}" 2>/dev/null \
      && echo "${now}" > "${file}.fetched-at" 2>/dev/null; then
    rm -f "${tmp}"
    _md_ci_file_out "${file}" "${dest}"
    return
  fi
  if [ -z "${err}" ] && [ -n "${dest}" ]; then
    # Downloaded, but the cache can't be written.
    cp "${tmp}" "${dest}"
    rm -f "${tmp}"
    return 0
  fi
  rm -f "${tmp}"
  if [ -s "${file}" ]; then
    _md_ci_file_out "${file}" "${dest}"
    return
  fi
  if [ -n "${dest}" ]; then
    [ -n "${err}" ] || err="${path}: not cached, and ${DDEV_MODULE_DEVELOPER_DATA_DIR} is not writable"
    printf '%s\n' "${err}" >&2
  fi
  return 1
}

_md_ci_file_out() {
  if [ -n "$2" ]; then
    cp "$1" "$2"
  else
    printf '%s\n' "$1"
  fi
}

# Print the name of every variable a variant's composer job can see (upstream
# files, main.yml's globals, the project's top-level variables, the template
# job's and the project's job variables), one per line, unsorted, possibly
# with duplicates. With <variant> empty, the globals only.
#
# Usage: ddev_module_developer_ci_versions_names <variant|"">
ddev_module_developer_ci_versions_names() {
  local variant="$1" key
  for key in "${!_MD_UPSTREAM_VARS[@]}"; do printf '%s\n' "${key}"; done
  _md_template_global_vars | cut -f1
  for key in "${!_MD_PROJECT_VARS[@]}"; do
    case "${key}" in
      "|"*) printf '%s\n' "${key#|}" ;;
      "${variant}|"*) [ -n "${variant}" ] && printf '%s\n' "${key#*|}" ;;
    esac
  done
  [ -z "${variant}" ] || _md_template_job_vars "${variant}" | cut -f1
}

# ---------------------------------------------------------------------------
# Variable resolution, GitLab-style
# ---------------------------------------------------------------------------

# Look up a variable as a composer job sees it, unexpanded. Precedence, lowest
# first: upstream files, main.yml's globals, the project's top-level
# variables, the template job's variables, the project's variables for the
# same job. (In GitLab a job's variables beat every global one, so a project's
# top-level DRUPAL_CORE doesn't reach the composer jobs, which all set their
# own; a job-level override in the project's file does.)
#
# Usage: _md_raw_var <variant> <NAME>     (variant may be empty: globals only)
_md_raw_var() {
  local variant="$1" name="$2" key value found=""

  if [ -n "${variant}" ]; then
    value="${_MD_PROJECT_VARS["${variant}|${name}"]+x}"
    if [ -n "${value}" ]; then printf '%s' "${_MD_PROJECT_VARS["${variant}|${name}"]}"; return 0; fi
    while IFS=$'\t' read -r key value; do
      if [ "${key}" = "${name}" ]; then printf '%s' "${value}"; return 0; fi
    done < <(_md_template_job_vars "${variant}")
  fi
  if [ -n "${_MD_PROJECT_VARS["|${name}"]+x}" ]; then
    printf '%s' "${_MD_PROJECT_VARS["|${name}"]}"; return 0
  fi
  while IFS=$'\t' read -r key value; do
    if [ "${key}" = "${name}" ]; then printf '%s' "${value}"; found=1; break; fi
  done < <(_md_template_global_vars)
  [ -n "${found}" ] && return 0
  if [ -n "${_MD_UPSTREAM_VARS["${name}"]+x}" ]; then
    printf '%s' "${_MD_UPSTREAM_VARS["${name}"]}"; return 0
  fi
  return 1
}

# Expand $NAME / ${NAME} references recursively (as GitLab does for
# variables), "$$" being a literal "$". Unknown variables expand to nothing.
# Usage: _md_expand <variant> <value> [<depth>]
_md_expand() {
  local variant="$1" value="$2" depth="${3:-0}" out="" name ref
  if [ "${depth}" -gt 10 ]; then printf '%s' "${value}"; return 0; fi
  while [ -n "${value}" ]; do
    if [[ "${value}" =~ ^([^\$]*)\$\$(.*)$ ]]; then
      out+="${BASH_REMATCH[1]}\$"
      value="${BASH_REMATCH[2]}"
    elif [[ "${value}" =~ ^([^\$]*)\$\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$ ]] \
      || [[ "${value}" =~ ^([^\$]*)\$([A-Za-z_][A-Za-z0-9_]*)(.*)$ ]]; then
      out+="${BASH_REMATCH[1]}"
      name="${BASH_REMATCH[2]}"
      value="${BASH_REMATCH[3]}"
      if ref="$(_md_raw_var "${variant}" "${name}")"; then
        out+="$(_md_expand "${variant}" "${ref}" $(( depth + 1 )))"
      fi
    else
      out+="${value}"
      value=""
    fi
  done
  printf '%s' "${out}"
}

# Print a variable's expanded value as a variant's composer job sees it, or as
# the pipeline's globals have it when <variant> is empty. Returns 1 when the
# variable is defined nowhere.
#
# Usage: ddev_module_developer_ci_versions_var <variant|""> <NAME>
ddev_module_developer_ci_versions_var() {
  local raw
  raw="$(_md_raw_var "$1" "$2")" || return 1
  _md_expand "$1" "${raw}"
}

# ---------------------------------------------------------------------------
# Public entry points
# ---------------------------------------------------------------------------

# Resolve the templates ref, load upstream (cache or download) and the active
# file's overrides. <ci_yml> may be empty (no active file: upstream defaults).
#
# Usage: ddev_module_developer_ci_versions_load <ci_yml>
ddev_module_developer_ci_versions_load() {
  local file="$1" variant key value

  _MD_UPSTREAM_VARS=()
  _MD_PROJECT_VARS=()
  DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE=""

  _md_resolve_templates_ref "${file}"
  _md_load_upstream

  while IFS=$'\t' read -r key value; do
    _MD_PROJECT_VARS["|${key}"]="${value}"
  done < <(ddev_module_developer_ci_vars "${file}")
  for variant in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    while IFS=$'\t' read -r key value; do
      _MD_PROJECT_VARS["${variant}|${key}"]="${value}"
    done < <(ddev_module_developer_ci_job_vars "${file}" "${_MD_VARIANT_JOB[${variant}]}")
  done
  while IFS=$'\t' read -r key value; do
    _MD_PROJECT_VARS["drupal-cms|${key}"]="${value}"
  done < <(ddev_module_developer_ci_job_vars "${file}" "${_MD_DCMS_JOB}")
}

# Whether <variant>'s opt-in is upstream's default: the project's
# .gitlab-ci.yml sets its OPT_IN_TEST_* variable neither at the top level nor
# on the variant's own job (call after ddev_module_developer_ci_versions_load).
#
# Usage: ddev_module_developer_ci_versions_opt_in_is_default <variant>
ddev_module_developer_ci_versions_opt_in_is_default() {
  local name="${_MD_VARIANT_OPT_IN[$1]:-}"
  [ "$1" != "drupal-cms" ] || name="OPT_IN_TEST_DRUPAL_CMS"
  [ -n "${name}" ] || return 1
  [ -z "${_MD_PROJECT_VARS["|${name}"]+x}" ] && [ -z "${_MD_PROJECT_VARS["$1|${name}"]+x}" ]
}

# Print one row per variant, tab-separated:
#
#   name  job  opted_in  core  php  stability  skip_reason
#
# - opted_in: 1, 0, or "?" when neither the project nor upstream says.
# - core / php: "?" when upstream is unavailable and the project doesn't set
#   them itself.
# - stability: MINIMUM_STABILITY_OVERRIDE, or "-" when the job doesn't set one.
# - skip_reason: why CI wouldn't run the variant even when opted in, or why it
#   can't run here; blank when nothing stops it. "upstream versions
#   unavailable" when nothing could be downloaded or read from the cache.
ddev_module_developer_ci_versions_rows() {
  local variant job opt core php stability reason check min max raw_php
  for variant in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    job="${_MD_VARIANT_JOB[${variant}]}"
    opt="$(ddev_module_developer_ci_versions_var "${variant}" "${_MD_VARIANT_OPT_IN[${variant}]}")" || opt="?"
    [ "${opt}" = "1" ] || [ "${opt}" = "?" ] || opt=0
    core="$(ddev_module_developer_ci_versions_var "${variant}" DRUPAL_CORE)"
    php="$(ddev_module_developer_ci_versions_var "${variant}" PHP_VERSION)"
    stability="$(ddev_module_developer_ci_versions_var "${variant}" MINIMUM_STABILITY_OVERRIDE)"
    [ -n "${stability}" ] || stability="-"
    reason=""

    if [ "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS}" = "unavailable" ]; then
      # Without upstream every CORE_*/PHP reference expands to nothing; only
      # literal values the project set itself are known.
      [ -n "${core}" ] || core="?"
      [ -n "${php}" ] || php="?"
      reason="upstream versions unavailable"
    else
      check="${_MD_VARIANT_BLANK_CHECK[${variant}]:-}"
      if [ -n "${check}" ] && [ -z "$(ddev_module_developer_ci_versions_var "${variant}" "${check}")" ]; then
        reason="${check} is blank"
      elif [ "${variant}" = "max-php" ]; then
        # .check-max-php-version-rule: suppressed when CORE_PHP_MIN equals
        # CORE_PHP_MAX and the job's PHP_VERSION is still one of the
        # template's references (not a project override).
        min="$(ddev_module_developer_ci_versions_var "${variant}" CORE_PHP_MIN)"
        max="$(ddev_module_developer_ci_versions_var "${variant}" CORE_PHP_MAX)"
        raw_php="$(_md_raw_var "${variant}" PHP_VERSION)"
        if [ "${min}" = "${max}" ] && { [ "${raw_php}" = '$_TARGET_PHP' ] || [ "${raw_php}" = '$CORE_PHP_MAX' ]; }; then
          reason="CORE_PHP_MAX equals CORE_PHP_MIN (${min})"
        fi
      fi
      if [ -z "${reason}" ] && [ -z "${core}" ]; then
        reason="DRUPAL_CORE is blank"
      fi
      if [ -z "${reason}" ]; then
        if [ -z "${php}" ]; then
          reason="PHP_VERSION is blank"
        elif ! command -v "php${php}" >/dev/null 2>&1; then
          reason="PHP ${php} not in image"
        fi
      fi
      [ -n "${core}" ] || core="-"
      [ -n "${php}" ] || php="-"
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${variant}" "${job}" "${opt}" "${core}" "${php}" "${stability}" "${reason}"
  done
}

# Print the `Drupal CMS` job's row, tab-separated, like
# ddev_module_developer_ci_versions_rows:
#
#   drupal-cms  "Drupal CMS"  opted_in  template  template_version  php  skip_reason
#
# - opted_in: OPT_IN_TEST_DRUPAL_CMS: 1, 0, or "?" when nothing says.
# - template / template_version: SITE_TEMPLATE and SITE_TEMPLATE_VERSION as
#   the job sees them; the version is "@stable" when blank, as the script's
#   ${SITE_TEMPLATE_VERSION:-@stable} has it. "?" when unknown.
# - php: PHP_VERSION ("?" when unknown, "-" when blank).
# - skip_reason: "upstream versions unavailable", "SITE_TEMPLATE is blank",
#   "PHP_VERSION is blank", "PHP X not in image", or blank.
ddev_module_developer_ci_versions_dcms_row() {
  local opt template version php reason=""
  opt="$(ddev_module_developer_ci_versions_var drupal-cms OPT_IN_TEST_DRUPAL_CMS)" || opt="?"
  [ "${opt}" = "1" ] || [ "${opt}" = "?" ] || opt=0
  template="$(ddev_module_developer_ci_versions_var drupal-cms SITE_TEMPLATE)"
  version="$(ddev_module_developer_ci_versions_var drupal-cms SITE_TEMPLATE_VERSION)"
  php="$(ddev_module_developer_ci_versions_var drupal-cms PHP_VERSION)"
  if [ "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS}" = "unavailable" ]; then
    [ -n "${template}" ] || template="?"
    [ -n "${php}" ] || php="?"
    reason="upstream versions unavailable"
  elif [ -z "${template}" ]; then
    reason="SITE_TEMPLATE is blank"
  elif [ -z "${php}" ]; then
    reason="PHP_VERSION is blank"
  elif ! command -v "php${php}" >/dev/null 2>&1; then
    reason="PHP ${php} not in image"
  fi
  [ -n "${version}" ] || version="@stable"
  [ -n "${template}" ] || template="-"
  [ -n "${php}" ] || php="-"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' drupal-cms "${_MD_DCMS_JOB}" "${opt}" "${template}" "${version}" "${php}" "${reason}"
}

# downloaded | cached | offline-cache | unavailable | missing (no
# ci/site-templates-ci-test.sh at DCMS_SOURCE: HTTP 404, so CI's job fails) |
# absent (main.yml gets the job's steps in neither way)
DDEV_MODULE_DEVELOPER_DCMS_STATUS=""
DDEV_MODULE_DEVELOPER_DCMS_NOTE=""
# How the templates get the job's steps: "script" (get-dcms-tag.php and
# ci/site-templates-ci-test.sh, 1.17.7 and later), "include" (drupal_cms's
# site-templates.ci.yml, before), "none", or "" (unknown).
DDEV_MODULE_DEVELOPER_DCMS_KIND=""
# The drupal_cms file checked (ci/site-templates-ci-test.sh or
# site-templates.ci.yml), its URL, its drupal_cms ref (DCMS_SOURCE as
# resolved, or the include's tag) and the downloaded file's sha256.
DDEV_MODULE_DEVELOPER_DCMS_FILE=""
DDEV_MODULE_DEVELOPER_DCMS_URL=""
DDEV_MODULE_DEVELOPER_DCMS_REF=""
DDEV_MODULE_DEVELOPER_DCMS_SHA=""
# "script" only: the variable DCMS_SOURCE came from and its value
# ("CMS_STABLE ~2.0", "_DRUPAL_CMS_TAG 2.3.0"), and why it couldn't be
# resolved to a release, when it couldn't.
DDEV_MODULE_DEVELOPER_DCMS_FROM=""
DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE=""

# Print the cache directory for what the templates' main.yml says about the
# Drupal CMS job (per templates ref).
_md_dcms_cache_dir() {
  printf '%s/drupal-cms' "$(_md_cache_dir)"
}

# Fetch <url> into the cache file <file> (its fetch time in <file>.fetched-at):
# the cached copy while it is fresh (MODULE_DEVELOPER_UPSTREAM_CACHE_TTL),
# else a download, else (offline) the cached copy whatever its age. With
# <cache-only> 1, the cached copy whatever its age and never a download. A
# download that <check> (a command given the file) rejects is not used.
# Sets _MD_FETCH_STATUS (cached, downloaded, offline-cache, missing: HTTP 404
# or no such file, with nothing cached; unavailable), _MD_FETCH_ERR and
# _MD_FETCH_FILE, the file to read. When the cache can't be written that is
# a temp file, also in _MD_FETCH_TMP, which the caller removes. Returns 1
# when there is no file.
#
# Usage: _md_fetch_cached <url> <file> [<cache-only>] [<check>]
_md_fetch_cached() {
  local url="$1" file="$2" cache_only="${3:-0}" check="${4:-}" now ttl fetched tmp err rc=0
  _MD_FETCH_STATUS="" _MD_FETCH_ERR="" _MD_FETCH_FILE="" _MD_FETCH_TMP=""
  now="$(date +%s)"
  ttl="$(_md_cache_ttl_seconds)"
  if [ -s "${file}" ]; then
    fetched="$(cat "${file}.fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
    if [ "${cache_only}" = "1" ] || { [ "${ttl}" -gt 0 ] && [ $(( now - fetched )) -lt "${ttl}" ]; }; then
      _MD_FETCH_STATUS="cached" _MD_FETCH_FILE="${file}"
      return 0
    fi
  fi
  if [ "${cache_only}" = "1" ]; then
    _MD_FETCH_STATUS="unavailable" _MD_FETCH_ERR="${url} isn't cached"
    return 1
  fi
  tmp="$(mktemp)"
  err="$(curl -fsSL --connect-timeout "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:-5}" \
    --max-time "${DDEV_MODULE_DEVELOPER_MAX_TIME:-30}" -o "${tmp}" "${url}" 2>&1)" || rc=$?
  if [ "${rc}" -eq 0 ] && [ -n "${check}" ] && ! "${check}" "${tmp}"; then
    rc=-1
    err="${url} isn't a usable ${url##*/}"
  fi
  if [ "${rc}" -eq 0 ]; then
    _MD_FETCH_STATUS="downloaded"
    if mkdir -p "$(dirname "${file}")" 2>/dev/null && cp "${tmp}" "${file}" 2>/dev/null \
        && echo "${now}" > "${file}.fetched-at" 2>/dev/null; then
      rm -f "${tmp}"
      _MD_FETCH_FILE="${file}"
    else
      _MD_FETCH_FILE="${tmp}" _MD_FETCH_TMP="${tmp}"
      _MD_FETCH_ERR="not cached: ${DDEV_MODULE_DEVELOPER_DATA_DIR} isn't writable (see TROUBLESHOOTING.md)"
    fi
    return 0
  fi
  rm -f "${tmp}"
  [ "${rc}" -eq -1 ] || err="could not download ${url}: ${err##*curl: }"
  _MD_FETCH_ERR="${err}"
  if [ -s "${file}" ]; then
    _MD_FETCH_STATUS="offline-cache" _MD_FETCH_FILE="${file}"
    return 0
  fi
  _MD_FETCH_STATUS="unavailable"
  # curl's 22 is an HTTP error (the code is in its message); 37, a file://
  # URL with no such file.
  if { [ "${rc}" -eq 22 ] && [[ "${err}" == *" 404"* ]]; } || [ "${rc}" -eq 37 ]; then
    _MD_FETCH_STATUS="missing"
  fi
  return 1
}

# Rewrite a https://git.drupalcode.org URL for
# MODULE_DEVELOPER_TEMPLATES_BASE_URL (test-only).
_md_dcms_base_url() {
  local base="${MODULE_DEVELOPER_TEMPLATES_BASE_URL:-https://git.drupalcode.org}"
  printf '%s' "${base%/}${1#https://git.drupalcode.org}"
}

# Read what <dir> (see _md_dcms_download) says: DDEV_MODULE_DEVELOPER_DCMS_KIND
# and, for "include", _URL / _REF / _FILE / _SHA; for "script",
# _MD_DCMS_SCRIPT_URL, the job's curl URL with $DCMS_SOURCE in it.
_md_dcms_read() {
  local dir="$1"
  DDEV_MODULE_DEVELOPER_DCMS_KIND="$(cat "${dir}/kind" 2>/dev/null)"
  _MD_DCMS_SCRIPT_URL=""
  case "${DDEV_MODULE_DEVELOPER_DCMS_KIND}" in
    include)
      DDEV_MODULE_DEVELOPER_DCMS_FILE="site-templates.ci.yml"
      DDEV_MODULE_DEVELOPER_DCMS_URL="$(cat "${dir}/include-url" 2>/dev/null)"
      [[ "${DDEV_MODULE_DEVELOPER_DCMS_URL}" =~ /-/raw/([^/]+)/site-templates\.ci\.yml$ ]] \
        && DDEV_MODULE_DEVELOPER_DCMS_REF="${BASH_REMATCH[1]}"
      [ ! -s "${dir}/site-templates.ci.yml" ] \
        || DDEV_MODULE_DEVELOPER_DCMS_SHA="$(sha256sum "${dir}/site-templates.ci.yml" | cut -d' ' -f1)"
      ;;
    script) _MD_DCMS_SCRIPT_URL="$(cat "${dir}/script-url" 2>/dev/null)" ;;
  esac
}

# Download main.yml for the resolved templates ref into <dir> and record in
# <dir>/kind how its `Drupal CMS` job gets its steps:
#   - "include": a remote include of drupal_cms's site-templates.ci.yml
#     (before 1.17.7), whose URL goes to <dir>/include-url and which is
#     downloaded to <dir>/site-templates.ci.yml;
#   - "script": the job's script runs get-dcms-tag.php and curls drupal_cms's
#     ci/site-templates-ci-test.sh (1.17.7 and later); that URL, with
#     $DCMS_SOURCE in it, goes to <dir>/script-url;
#   - "none": neither.
# Prints the error and returns 1 on failure.
_md_dcms_download() {
  local dir="$1" url script err
  _md_download_file "includes/include.drupalci.main.yml" "${dir}/main.yml" || return 1
  url="$(yq -r '.include[]? | select(has("remote")) | .remote' "${dir}/main.yml" 2>/dev/null \
    | grep -E '/drupal_cms/-/raw/[^/]+/site-templates\.ci\.yml$' | head -n 1)"
  script="$(yq -r '.["Drupal CMS"].script' "${dir}/main.yml" 2>/dev/null)"
  rm -f "${dir}/main.yml"
  if [ -n "${url}" ]; then
    printf '%s' "${url}" > "${dir}/include-url"
    if ! err="$(curl -fsSL --connect-timeout "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:-5}" \
        --max-time "${DDEV_MODULE_DEVELOPER_MAX_TIME:-30}" -o "${dir}/site-templates.ci.yml" "$(_md_dcms_base_url "${url}")" 2>&1)"; then
      printf 'could not download %s: %s' "$(_md_dcms_base_url "${url}")" "${err##*curl: }"
      return 1
    fi
    echo include > "${dir}/kind"
    return 0
  fi
  url="$(grep -oE 'https://[^ "]+/ci/site-templates-ci-test\.sh' <<< "${script}" | head -n 1)"
  if [ -n "${url}" ] && grep -q 'get-dcms-tag\.php' <<< "${script}"; then
    printf '%s' "${url}" > "${dir}/script-url"
    echo script > "${dir}/kind"
    return 0
  fi
  echo none > "${dir}/kind"
}

# What the templates' main.yml says (see _md_dcms_download), with the same
# cache, TTL and offline fallback as the variable files; <cache-only> 1 never
# downloads. Sets DDEV_MODULE_DEVELOPER_DCMS_KIND (see _md_dcms_read) and
# _STATUS and _NOTE (used as they are for "include"). Returns 1 when nothing
# is known.
_md_dcms_templates() {
  local cache_only="$1" cache now ttl fetched="" tmp err rc=0 complete=""
  cache="$(_md_dcms_cache_dir)"
  now="$(date +%s)"
  ttl="$(_md_cache_ttl_seconds)"
  # A cache without `kind` is from an older version of the add-on.
  if [ -s "${cache}/fetched-at" ] && [ -s "${cache}/kind" ]; then
    complete=1
    fetched="$(cat "${cache}/fetched-at" 2>/dev/null)"
    [[ "${fetched}" =~ ^[0-9]+$ ]] || fetched=0
  fi
  if [ -n "${complete}" ] && { [ "${cache_only}" = "1" ] || { [ "${ttl}" -gt 0 ] && [ $(( now - fetched )) -lt "${ttl}" ]; }; }; then
    _md_dcms_read "${cache}"
    DDEV_MODULE_DEVELOPER_DCMS_STATUS="cached"
    return 0
  fi
  if [ "${cache_only}" = "1" ]; then
    return 1
  fi

  tmp="$(mktemp -d)"
  err="$(_md_dcms_download "${tmp}")" || rc=$?
  if [ "${rc}" -eq 0 ]; then
    if mkdir -p "${cache}" 2>/dev/null \
        && rm -f "${cache:?}/kind" "${cache:?}/include-url" "${cache:?}/script-url" "${cache:?}/site-templates.ci.yml" \
        && cp "${tmp}"/* "${cache}/" 2>/dev/null && echo "${now}" > "${cache}/fetched-at" 2>/dev/null; then
      _md_dcms_read "${cache}"
    else
      DDEV_MODULE_DEVELOPER_DCMS_NOTE="not cached: ${DDEV_MODULE_DEVELOPER_DATA_DIR} isn't writable (see TROUBLESHOOTING.md)"
      _md_dcms_read "${tmp}"
    fi
    rm -rf "${tmp:?}"
    DDEV_MODULE_DEVELOPER_DCMS_STATUS="downloaded"
    return 0
  fi
  rm -rf "${tmp:?}"
  DDEV_MODULE_DEVELOPER_DCMS_NOTE="${err}"
  if [ -n "${complete}" ]; then
    _md_dcms_read "${cache}"
    DDEV_MODULE_DEVELOPER_DCMS_STATUS="offline-cache"
    return 0
  fi
  return 1
}

# Whether <file> looks like a release history from updates.drupal.org.
_md_dcms_releases_ok() {
  grep -q '<releases>' "$1" && grep -q '<supported_branches>' "$1"
}

# Resolve DCMS_SOURCE as the job's get-dcms-tag.php does, by running that
# script (from the templates' scripts/assets ref, as CI's
# get-file-via-curl.sh fetches it) on the container's php: _DRUPAL_CMS_TAG
# as the job sees it, else CMS_STABLE; a `~` value becomes the latest stable
# supported release that matches it, from the release history at its
# CMS_RELEASES_ENDPOINT, else stays as it is. The release history is fetched
# here (cache, TTL, offline fallback, timeouts) and the script is pointed at
# that copy, so it never goes to the network itself.
# MODULE_DEVELOPER_CMS_RELEASES_URL (test-only; may be file://) replaces the
# endpoint. Sets DDEV_MODULE_DEVELOPER_DCMS_REF, _FROM and _RESOLVE_NOTE.
# Returns 1 when the result is a `~` value no release could be looked up for.
_md_dcms_resolve() {
  local cache_only="$1" tag stable source script="" tmp endpoint url xml=/nonexistent out cache
  tag="$(ddev_module_developer_ci_versions_var drupal-cms _DRUPAL_CMS_TAG)"
  stable="$(ddev_module_developer_ci_versions_var drupal-cms CMS_STABLE)"
  if [ -n "${tag}" ]; then
    source="${tag}" DDEV_MODULE_DEVELOPER_DCMS_FROM="_DRUPAL_CMS_TAG ${tag}"
  else
    source="${stable}" DDEV_MODULE_DEVELOPER_DCMS_FROM="CMS_STABLE ${stable:-(blank)}"
  fi
  DDEV_MODULE_DEVELOPER_DCMS_REF="${source}"
  _MD_FETCH_TMP=""
  tmp="$(mktemp -d)"
  if [ "${cache_only}" = "1" ]; then
    cache="$(_md_files_cache_dir)/scripts/get-dcms-tag.php"
    [ ! -s "${cache}" ] || cp "${cache}" "${tmp}/get-dcms-tag.php"
  else
    ddev_module_developer_ci_file scripts/get-dcms-tag.php "${tmp}/get-dcms-tag.php" 2>/dev/null || true
  fi
  if [ -s "${tmp}/get-dcms-tag.php" ]; then
    script="${tmp}/get-dcms-tag.php"
  elif [ "${source:0:1}" = "~" ]; then
    DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE="the templates' scripts/get-dcms-tag.php is unavailable"
  fi
  if [ -n "${script}" ] && [ "${source:0:1}" = "~" ]; then
    endpoint="$(sed -n "s/^const CMS_RELEASES_ENDPOINT = '\([^']*\)';\$/\1/p" "${script}")"
    url="${MODULE_DEVELOPER_CMS_RELEASES_URL:-${endpoint}}"
    if [ -z "${endpoint}" ]; then
      DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE="get-dcms-tag.php has no CMS_RELEASES_ENDPOINT this add-on knows how to point at its cache"
      script=""
    elif _md_fetch_cached "${url}" "${DDEV_MODULE_DEVELOPER_DATA_DIR}/cache/upstream/drupal-cms-releases/${url//[^A-Za-z0-9._-]/_}.xml" \
        "${cache_only}" _md_dcms_releases_ok; then
      xml="${_MD_FETCH_FILE}"
    else
      DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE="the Drupal CMS releases are unavailable: ${_MD_FETCH_ERR}"
      script=""
    fi
  fi
  if [ -n "${script}" ]; then
    # The one line changed: the endpoint, to the copy fetched above.
    sed -i "s|^const CMS_RELEASES_ENDPOINT = '[^']*';\$|const CMS_RELEASES_ENDPOINT = '${xml//|/\\|}';|" "${script}"
    (cd "${tmp}" && env -u SCRIPT_VERBOSE CMS_STABLE="${stable}" _DRUPAL_CMS_TAG="${tag}" \
      php get-dcms-tag.php >/dev/null 2>&1)
    out="$(head -n 1 "${tmp}/get_dcms_tag_output.txt" 2>/dev/null)"
    [ -z "${out}" ] || DDEV_MODULE_DEVELOPER_DCMS_REF="${out}"
  fi
  [ -z "${_MD_FETCH_TMP}" ] || rm -f "${_MD_FETCH_TMP}"
  rm -rf "${tmp:?}"
  if [ "${DDEV_MODULE_DEVELOPER_DCMS_REF:0:1}" = "~" ] && [ -n "${DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE}" ]; then
    return 1
  fi
  return 0
}

# Find the drupal_cms file the templates' `Drupal CMS` job takes its steps
# from, for the resolved templates ref (call after
# ddev_module_developer_ci_versions_load): from 1.17.7,
# ci/site-templates-ci-test.sh at DCMS_SOURCE (see _md_dcms_resolve); before,
# the site-templates.ci.yml main.yml includes. Each has the same cache, TTL
# and offline fallback as the variable files. Sets
# DDEV_MODULE_DEVELOPER_DCMS_STATUS / _NOTE / _KIND / _FILE / _URL / _REF /
# _SHA / _FROM / _RESOLVE_NOTE. With <cache-only> 1, never downloads (the
# status is then "cached" or "unavailable"). Returns 1 when nothing is known.
#
# Usage: ddev_module_developer_ci_versions_dcms [<cache-only>]
ddev_module_developer_ci_versions_dcms() {
  local cache_only="${1:-0}" repo path
  DDEV_MODULE_DEVELOPER_DCMS_STATUS="" DDEV_MODULE_DEVELOPER_DCMS_NOTE="" DDEV_MODULE_DEVELOPER_DCMS_KIND=""
  DDEV_MODULE_DEVELOPER_DCMS_FILE="" DDEV_MODULE_DEVELOPER_DCMS_URL="" DDEV_MODULE_DEVELOPER_DCMS_REF=""
  DDEV_MODULE_DEVELOPER_DCMS_SHA="" DDEV_MODULE_DEVELOPER_DCMS_FROM="" DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE=""

  if ! _md_dcms_templates "${cache_only}"; then
    DDEV_MODULE_DEVELOPER_DCMS_STATUS="unavailable"
    return 1
  fi
  case "${DDEV_MODULE_DEVELOPER_DCMS_KIND}" in
    include) return 0 ;;
    script) ;;
    *) DDEV_MODULE_DEVELOPER_DCMS_STATUS="absent"; return 0 ;;
  esac

  DDEV_MODULE_DEVELOPER_DCMS_FILE="ci/site-templates-ci-test.sh"
  if ! _md_dcms_resolve "${cache_only}"; then
    DDEV_MODULE_DEVELOPER_DCMS_STATUS="unavailable"
    return 0
  fi
  DDEV_MODULE_DEVELOPER_DCMS_URL="${_MD_DCMS_SCRIPT_URL//\$\{DCMS_SOURCE\}/${DDEV_MODULE_DEVELOPER_DCMS_REF}}"
  DDEV_MODULE_DEVELOPER_DCMS_URL="${DDEV_MODULE_DEVELOPER_DCMS_URL//\$DCMS_SOURCE/${DDEV_MODULE_DEVELOPER_DCMS_REF}}"
  repo="project/drupal_cms" path="${DDEV_MODULE_DEVELOPER_DCMS_FILE}"
  if [[ "${DDEV_MODULE_DEVELOPER_DCMS_URL}" =~ ^https://[^/]+/(.+)/-/raw/[^/]+/(.+)$ ]]; then
    repo="${BASH_REMATCH[1]}" path="${BASH_REMATCH[2]}"
  fi
  DDEV_MODULE_DEVELOPER_DCMS_FILE="${path}"
  _md_fetch_cached "$(_md_dcms_base_url "${DDEV_MODULE_DEVELOPER_DCMS_URL}")" \
    "$(_md_cache_key_dir "${repo}" "${DDEV_MODULE_DEVELOPER_DCMS_REF}")/${path}" "${cache_only}"
  DDEV_MODULE_DEVELOPER_DCMS_STATUS="${_MD_FETCH_STATUS}"
  DDEV_MODULE_DEVELOPER_DCMS_NOTE="${_MD_FETCH_ERR:-${DDEV_MODULE_DEVELOPER_DCMS_NOTE}}"
  if [ -n "${_MD_FETCH_FILE}" ]; then
    DDEV_MODULE_DEVELOPER_DCMS_SHA="$(sha256sum "${_MD_FETCH_FILE}" | cut -d' ' -f1)"
    [ -z "${_MD_FETCH_TMP}" ] || rm -f "${_MD_FETCH_TMP}"
  fi
  return 0
}

# Print "drupal_cms <ref>" for the file ddev_module_developer_ci_versions_dcms
# found, or nothing when its ref isn't known (or is a `~` value that wasn't
# resolved).
ddev_module_developer_ci_versions_dcms_label() {
  case "${DDEV_MODULE_DEVELOPER_DCMS_REF}" in
    "" | "~"*) ;;
    *) printf 'drupal_cms %s' "${DDEV_MODULE_DEVELOPER_DCMS_REF}" ;;
  esac
}

# Print a note when what ddev_module_developer_ci_versions_dcms found differs
# from the copy this add-on mirrors, or can't be checked; nothing when it
# matches.
ddev_module_developer_ci_versions_dcms_note() {
  local mref="${_MD_DCMS_MIRRORED_REF}" msha="${_MD_DCMS_MIRRORED_SHA}" mfile="ci/site-templates-ci-test.sh"
  if [ "${DDEV_MODULE_DEVELOPER_DCMS_KIND}" = "include" ]; then
    mref="${_MD_DCMS_MIRRORED_INCLUDE_REF}" msha="${_MD_DCMS_MIRRORED_INCLUDE_SHA}" mfile="site-templates.ci.yml"
  fi
  case "${DDEV_MODULE_DEVELOPER_DCMS_STATUS}" in
    absent)
      printf "the templates at %s take the Drupal CMS job's steps from neither drupal_cms's ci/site-templates-ci-test.sh nor its site-templates.ci.yml; this add-on follows its %s %s" \
        "${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}" "${mfile}" "${mref}"
      ;;
    missing)
      printf "drupal_cms %s has no %s (from %s), so CI's job fails" \
        "${DDEV_MODULE_DEVELOPER_DCMS_REF}" "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" "${DDEV_MODULE_DEVELOPER_DCMS_FROM}"
      ;;
    unavailable | "")
      if [ -n "${DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE}" ]; then
        printf "the Drupal CMS release for %s couldn't be resolved (%s), so %s couldn't be checked against the %s copy this add-on follows" \
          "${DDEV_MODULE_DEVELOPER_DCMS_FROM}" "${DDEV_MODULE_DEVELOPER_DCMS_RESOLVE_NOTE}" "${mfile}" "${mref}"
      else
        printf "drupal_cms's %s couldn't be checked against the %s copy this add-on follows" "${mfile}" "${mref}"
      fi
      ;;
    *)
      if [ -n "${DDEV_MODULE_DEVELOPER_DCMS_SHA}" ] && [ "${DDEV_MODULE_DEVELOPER_DCMS_SHA}" != "${msha}" ]; then
        printf '%s at drupal_cms %s differs from the %s copy this add-on follows; results may differ from CI' \
          "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" "${DDEV_MODULE_DEVELOPER_DCMS_REF:-?}" "${mref}"
      fi
      ;;
  esac
}

# Print the phpstan / phpunit jobs main.yml defines for <variant>, one per
# line as `tool<TAB>job name`, e.g. `phpstan<TAB>phpstan (next minor)`. The job
# name is the tool plus the composer job's suffix.
#
# Usage: ddev_module_developer_ci_versions_jobs <variant>
ddev_module_developer_ci_versions_jobs() {
  local variant="$1" composer_job tool suffix=""
  composer_job="${_MD_VARIANT_JOB[${variant}]:-}"
  [ -n "${composer_job}" ] || return 1
  case "${composer_job}" in
    *" ("*) suffix=" (${composer_job#* (}" ;;
  esac
  for tool in ${_MD_VARIANT_TOOLS[${variant}]}; do
    printf '%s\t%s%s\n' "${tool}" "${tool}" "${suffix}"
  done
}

# Print <NAME> as the active file sets it for CI's <tool> job (phpunit,
# phpstan, …) of <variant>: the variant's own job (`phpstan (next minor)`),
# then the plain <tool> job, then the top-level variables, with $VAR
# references expanded. A value set to '' counts as set, as in GitLab: it
# prints nothing and returns 0. Nothing, and 1, when the file doesn't set it.
# <variant> may be empty (a job with no variants, such as eslint).
# Usage: ddev_module_developer_ci_tool_file_var <ci yml> <tool> <variant> <NAME>
ddev_module_developer_ci_tool_file_var() {
  local yml="$1" tool="$2" variant="$3" name="$4" job="" value
  [ -z "${variant}" ] || job="$(ddev_module_developer_ci_versions_jobs "${variant}" 2>/dev/null | awk -F'\t' -v t="${tool}" '$1 == t {print $2}')"
  for job in ${job:+"${job}"} "${tool}" ""; do
    if [ -n "${job}" ]; then
      value="$(ddev_module_developer_ci_job_var "${yml}" "${job}" "${name}")"
    else
      value="$(ddev_module_developer_ci_var "${yml}" "${name}")"
    fi
    if [ -n "${value}" ] || _md_file_sets "${yml}" "${job}" "${name}"; then
      _md_expand "" "${value}"
      return 0
    fi
  done
  return 1
}

# Whether the file's <job> (top level when empty) sets <NAME>, even to ''.
# Usage: _md_file_sets <ci yml> <job|""> <NAME>
_md_file_sets() {
  local list
  if [ -n "$2" ]; then
    list="$(ddev_module_developer_ci_job_vars "$1" "$2")"
  else
    list="$(ddev_module_developer_ci_vars "$1")"
  fi
  printf '%s\n' "${list}" | awk -F'\t' -v n="$3" '$1 == n {f = 1} END {exit !f}'
}

# Print <NAME> as CI's <tool> job of <variant> sees it: the active file (see
# ddev_module_developer_ci_tool_file_var), else main.yml's globals and the
# upstream variables.yml default. Needs ddev_module_developer_ci_versions_load.
# Usage: ddev_module_developer_ci_tool_var <ci yml> <tool> <variant> <NAME>
ddev_module_developer_ci_tool_var() {
  ddev_module_developer_ci_tool_file_var "$@" && return 0
  ddev_module_developer_ci_versions_var "" "$4"
}

# Print <NAME> as CI's <job> job (eslint, stylelint, cspell, composer-lint)
# sees it, with the environment as a local override: the active file (the
# job's variables:, then the top level; see
# ddev_module_developer_ci_tool_file_var), else the environment variable when
# it is set (even to ''), else upstream's default. Returns 1 when none of them
# has it (upstream unavailable). Needs ddev_module_developer_ci_versions_load.
# Usage: ddev_module_developer_ci_job_env_var <ci yml> <job> <NAME>
ddev_module_developer_ci_job_env_var() {
  ddev_module_developer_ci_tool_file_var "$1" "$2" "" "$3" && return 0
  if [ -n "${!3+x}" ]; then
    printf '%s' "${!3}"
    return 0
  fi
  ddev_module_developer_ci_versions_var "" "$3"
}

# The test types run-tests.sh's --types takes, as the tests/src/<directory>
# a module's test classes of that type are in (PhpUnitTestDiscovery: a
# class's type is its namespace's segment after Drupal\Tests\<module>).
# PHPUnit-Unit-Component is core's alone.
declare -gA _MD_PU_TYPE_DIRS=(
  [PHPUnit-Unit]=Unit
  [PHPUnit-Unit-Component]=""
  [PHPUnit-Kernel]=Kernel
  [PHPUnit-Functional]=Functional
  [PHPUnit-FunctionalJavascript]=FunctionalJavascript
  [PHPUnit-Build]=Build
)
_MD_PU_ALL_TYPE_DIRS="Unit Kernel Functional FunctionalJavascript Build"

# Resolve how CI's phpunit job of <variant> (current for the site) chooses
# and runs its tests, from _PHPUNIT_CONCURRENT, _PHPUNIT_TESTGROUPS,
# _PHPUNIT_EXTRA and _RUNTESTS_EXTRA as that job sees them
# (ddev_module_developer_ci_tool_var), mirroring main.yml's
# .phpunit-check-extra-variable and .phpunit-base-script (read at 293f46e0).
# Sets:
#   MD_PU_CONCURRENT  "0" (CI runs the phpunit binary) or "1" (run-tests.sh;
#                     any other value too, with a note)
#   MD_PU_GROUP       the groups for --group (spaces removed), or nothing
#                     (--all, or blank: CI's parallel matrix decides)
#   MD_PU_ARGS        PHPUnit arguments: _PHPUNIT_EXTRA word-split (0), or
#                     the translated _RUNTESTS_EXTRA options (1)
#   MD_PU_TYPES_SET   1 when _RUNTESTS_EXTRA has --types
#   MD_PU_TYPES       the tests/src/<directory> names --types keeps
#   MD_PU_SUPPRESS    1 for run-tests.sh's --suppress-deprecations
#   MD_PU_NOTES       lines for stderr: what was applied, and what wasn't
#   MD_PU_TESTGROUPS  _PHPUNIT_TESTGROUPS with spaces removed (--all kept),
#                     for run-tests.sh itself
#   MD_PU_RUNTESTS    _RUNTESTS_EXTRA as CI passes it (after its copy from
#                     _PHPUNIT_EXTRA; '-' as empty), for run-tests.sh itself
#   MD_PU_COPY_NOTE   the note on that copy, or nothing
# Returns 1, with MD_PU_ERROR set to CI's message, when CI's job would exit 1
# because the variable for the runner it uses has the other one's options.
# Needs ddev_module_developer_ci_versions_load.
#
# Usage: ddev_module_developer_ci_phpunit_selection <ci yml> <variant>
ddev_module_developer_ci_phpunit_selection() {
  local yml="$1" variant="${2:-current}" groups extra runtests word name value i
  local phpunit_only runtests_only untranslated=() unknown=() types=() words dirs
  MD_PU_CONCURRENT=1 MD_PU_GROUP="" MD_PU_ARGS=() MD_PU_TYPES_SET=0 MD_PU_TYPES=""
  MD_PU_SUPPRESS=0 MD_PU_NOTES=() MD_PU_ERROR=""
  MD_PU_TESTGROUPS="" MD_PU_RUNTESTS="" MD_PU_COPY_NOTE=""

  MD_PU_CONCURRENT="$(ddev_module_developer_ci_tool_var "${yml}" phpunit "${variant}" _PHPUNIT_CONCURRENT)"
  groups="$(ddev_module_developer_ci_tool_var "${yml}" phpunit "${variant}" _PHPUNIT_TESTGROUPS)"
  extra="$(ddev_module_developer_ci_tool_var "${yml}" phpunit "${variant}" _PHPUNIT_EXTRA)"
  runtests="$(ddev_module_developer_ci_tool_var "${yml}" phpunit "${variant}" _RUNTESTS_EXTRA)"
  case "${MD_PU_CONCURRENT}" in
    0 | 1) ;;
    "") MD_PU_CONCURRENT=1 ;;
    *)
      MD_PU_NOTES+=("_PHPUNIT_CONCURRENT is '${MD_PU_CONCURRENT}', which CI's phpunit job doesn't run any tests for (only 0 and 1); running as with 1.")
      MD_PU_CONCURRENT=1
      ;;
  esac
  # CI removes every space, so "a, b" is "a,b"; --group splits on commas.
  groups="${groups// /}"
  MD_PU_TESTGROUPS="${groups}"
  [ "${groups}" = "--all" ] || MD_PU_GROUP="${groups}"

  # main.yml's two lists, verbatim.
  local fixed='(--(testdox|group|no-coverage|no-configuration|process-isolation|debug|stop-on-[a-z]+|fail-on-[a-z-]+))'
  local values='(-c|--(filter|exclude-group|testsuite|exclude-testsuite|coverage-[a-z-]+|configuration|bootstrap|log-junit|order-by|random-order-seed|colors))[=[:space:]]+[[:graph:]]+'
  phpunit_only="[[:space:]]*${fixed}|[[:space:]]*${values}"
  runtests_only='(--sqlite|--dburl|--concurrency|--keep-results(-table)?|--non-html|--die-on-fail|--debug-discovery|--list-files(-json)?|--ci-parallel-node-(total|index)|--phpunit-configuration|--suppress-deprecations|--types|--module|--class|--file|--clean|--directory|--xml)'

  if [ "${MD_PU_CONCURRENT}" = "1" ] && [ -z "${runtests}" ] && [ -n "${extra}" ]; then
    # CI's copy for backwards compatibility, -c/--configuration renamed and
    # phpunit-only options removed (its unquoted echo collapses spaces).
    # shellcheck disable=SC2086
    runtests="$(echo ${extra} | sed -E "s/(-c|--configuration)[=[:space:]]+/--phpunit-configuration /gi")"
    # shellcheck disable=SC2086
    runtests="$(echo ${runtests} | sed -E "s/${phpunit_only}//gi")"
    MD_PU_COPY_NOTE="_PHPUNIT_EXTRA is set but _PHPUNIT_CONCURRENT is 1 and _RUNTESTS_EXTRA is blank, so CI copies it to _RUNTESTS_EXTRA as '${runtests}' (set _RUNTESTS_EXTRA, or '-' for none, to stop it)."
    MD_PU_NOTES+=("${MD_PU_COPY_NOTE}")
  fi
  [ "${runtests}" != "-" ] || runtests=""
  MD_PU_RUNTESTS="${runtests}"

  if [ -n "${extra}" ] && [ "${MD_PU_CONCURRENT}" = "0" ] && [[ ${extra} =~ ${runtests_only} ]]; then
    MD_PU_ERROR="_PHPUNIT_EXTRA ('${extra}') contains run-tests.sh option(s), not supported by the 'phpunit' binary. CI's phpunit job exits 1 here."
    return 1
  fi
  if [ -n "${runtests}" ] && [ "${MD_PU_CONCURRENT}" = "1" ] && [[ ${runtests} =~ ${phpunit_only} ]]; then
    MD_PU_ERROR="_RUNTESTS_EXTRA ('${runtests}') contains 'phpunit' binary option(s), not supported by run-tests.sh. CI's phpunit job exits 1 here."
    return 1
  fi

  if [ "${MD_PU_CONCURRENT}" = "0" ]; then
    read -ra MD_PU_ARGS <<<"${extra}"
  else
    read -ra words <<<"${runtests}"
    for ((i = 0; i < ${#words[@]}; i++)); do
      word="${words[i]}"
      name="${word%%=*}"
      value=""
      case "${name}" in
        --phpunit-configuration | --types | --url | --sqlite | --dburl | --php | --concurrency | --module | --directory | --repeat | --xml | --ci-parallel-node-index | --ci-parallel-node-total)
          if [ "${word}" != "${name}" ]; then
            value="${word#*=}"
          else
            i=$((i + 1))
            value="${words[i]:-}"
          fi
          ;;
      esac
      case "${name}" in
        --types)
          MD_PU_TYPES_SET=1
          types+=("${value//,/ }")
          ;;
        --phpunit-configuration) MD_PU_ARGS+=("--configuration=${value}") ;;
        --suppress-deprecations) MD_PU_SUPPRESS=1 ;;
        # How run-tests.sh runs and reports; not which tests, or the result.
        --url | --sqlite | --dburl | --php | --concurrency | --repeat | --xml | --ci-parallel-node-index | --ci-parallel-node-total | \
          --color | --verbose | --keep-results | --keep-results-table | --non-html | --die-on-fail | --debug-discovery | --all)
          ;;
        --module | --class | --file | --directory | --list | --list-files | --list-files-json | --clean | --help)
          untranslated+=("${word}${value:+ ${value}}")
          ;;
        *) untranslated+=("${word}") ;;
      esac
    done
    if [ "${MD_PU_TYPES_SET}" = "1" ]; then
      for word in ${types[*]}; do
        if [ -n "${_MD_PU_TYPE_DIRS[${word}]+set}" ]; then
          [ -z "${_MD_PU_TYPE_DIRS[${word}]}" ] || MD_PU_TYPES+="${MD_PU_TYPES:+ }${_MD_PU_TYPE_DIRS[${word}]}"
        else
          unknown+=("${word}")
        fi
      done
      dirs="$(printf 'tests/src/%s, ' ${MD_PU_TYPES})"
      MD_PU_NOTES+=("_RUNTESTS_EXTRA's --types: only the tests in ${dirs%, } run, as in CI.")
      [ -n "${MD_PU_TYPES}" ] || MD_PU_NOTES[-1]="_RUNTESTS_EXTRA's --types names no test type a module has, so no tests run, as in CI."
      [ "${#unknown[@]}" -eq 0 ] || MD_PU_NOTES+=("_RUNTESTS_EXTRA's --types has test types run-tests.sh doesn't know: ${unknown[*]}.")
    fi
    [ "${MD_PU_SUPPRESS}" = "0" ] || MD_PU_NOTES+=("_RUNTESTS_EXTRA's --suppress-deprecations: deprecations don't fail the run, as in CI.")
    [ "${#untranslated[@]}" -eq 0 ] || MD_PU_NOTES+=("Not applied here from _RUNTESTS_EXTRA (no PHPUnit equivalent): ${untranslated[*]}. Tests CI leaves out because of them run here.")
  fi
  [ -z "${MD_PU_GROUP}" ] || MD_PU_NOTES+=("_PHPUNIT_TESTGROUPS: only the ${MD_PU_GROUP} group(s) run (--group ${MD_PU_GROUP}), as in CI.")
  [ "${MD_PU_CONCURRENT}" = "1" ] || [ -z "${extra}" ] || MD_PU_NOTES+=("_PHPUNIT_EXTRA (_PHPUNIT_CONCURRENT is 0): ${extra}")
  return 0
}

# Print a one-line description of where the upstream versions came from.
ddev_module_developer_ci_versions_source() {
  local when="" age failure="OFFLINE"
  # An HTTP error (e.g. 404 for a ref that doesn't exist) isn't "offline".
  case "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}" in
    *"returned error"*) failure="DOWNLOAD FAILED" ;;
  esac
  if [ -n "${DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT}" ]; then
    when="$(date -u -d "@${DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT}" '+%Y-%m-%d %H:%M UTC' 2>/dev/null)"
    age=$(( $(date +%s) - DDEV_MODULE_DEVELOPER_UPSTREAM_FETCHED_AT ))
  fi
  case "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS}" in
    downloaded)
      printf 'downloaded just now'
      [ -z "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}" ] || printf ' (%s)' "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}"
      ;;
    cached)
      printf 'cached, downloaded %s (%s ago)' "${when}" "$(_md_human_age "${age}")"
      ;;
    offline-cache)
      printf '%s, using the cache from %s (%s ago); %s' "${failure}" "${when}" "$(_md_human_age "${age}")" "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}"
      ;;
    unavailable)
      printf '%s and nothing cached, so versions are unknown; %s' "${failure}" "${DDEV_MODULE_DEVELOPER_UPSTREAM_NOTE}"
      ;;
  esac
}

_md_human_age() {
  local s="$1"
  if [ "${s}" -lt 60 ]; then printf '%ss' "${s}"
  elif [ "${s}" -lt 3600 ]; then printf '%sm' $(( s / 60 ))
  elif [ "${s}" -lt 172800 ]; then printf '%sh' $(( s / 3600 ))
  else printf '%sd' $(( s / 86400 ))
  fi
}

# ---------------------------------------------------------------------------
# The environment versus CI (checks' environment warnings, phpcompat)
# ---------------------------------------------------------------------------

# Print the lowest PHP version any CI job for the module uses: the current
# composer job's PHP_VERSION (it runs even with OPT_IN_TEST_CURRENT=0, as the
# lint jobs need it), plus each opted-in variant CI would run. A variant that
# is only missing its php${V} here still counts: CI runs it. Returns 1 when no
# version is known (upstream unavailable and the project sets none).
#
# Usage: ddev_module_developer_ci_versions_min_php
ddev_module_developer_ci_versions_min_php() {
  local name job opted core php stability reason versions=()
  while IFS=$'\t' read -r name job opted core php stability reason; do
    if [ "${name}" != "current" ]; then
      [ "${opted}" = "1" ] || continue
      case "${reason}" in
        CORE_*" is blank" | "CORE_PHP_MAX equals"* | "DRUPAL_CORE is blank" | \
        "PHP_VERSION is blank" | "upstream versions unavailable") continue ;;
      esac
    fi
    [[ "${php}" =~ ^[0-9]+\.[0-9]+$ ]] && versions+=("${php}")
  done < <(ddev_module_developer_ci_versions_rows)
  [ "${#versions[@]}" -gt 0 ] || return 1
  printf '%s\n' "${versions[@]}" | sort -V | head -n 1
}

# Compare two dotted versions numerically, up to three components (missing
# ones are 0). Prints -1, 0 or 1.
_md_ver_cmp() {
  local -a a b
  local i x y
  IFS=. read -r -a a <<< "$1"
  IFS=. read -r -a b <<< "$2"
  for i in 0 1 2; do
    x="${a[$i]:-0}"; y="${b[$i]:-0}"
    [[ "${x}" =~ ^[0-9]+$ ]] || x=0
    [[ "${y}" =~ ^[0-9]+$ ]] || y=0
    if [ "$((10#${x}))" -lt "$((10#${y}))" ]; then echo -1; return; fi
    if [ "$((10#${x}))" -gt "$((10#${y}))" ]; then echo 1; return; fi
  done
  echo 0
}

# Set _MD_LO / _MD_HI to the range a Composer constraint allows, as X.Y.Z
# versions (_MD_HI exclusive), for the forms the CORE_* labels use: ~X, ~X.Y,
# ~X.Y.Z, ^X[.Y[.Z]], X.Y.*, X.Y.x-dev, X.x-dev and an exact X.Y.Z. Returns 1
# for anything else (main-dev, ranges, "||").
_md_constraint_range() {
  local c="${1// /}"
  if [[ "${c}" =~ ^~([0-9]+)(\.([0-9]+))?$ ]]; then
    _MD_LO="${BASH_REMATCH[1]}.${BASH_REMATCH[3]:-0}.0"
    _MD_HI="$(( BASH_REMATCH[1] + 1 )).0.0"
  elif [[ "${c}" =~ ^~([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    _MD_LO="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
    _MD_HI="${BASH_REMATCH[1]}.$(( BASH_REMATCH[2] + 1 )).0"
  elif [[ "${c}" =~ ^\^([0-9]+)(\.([0-9]+))?(\.([0-9]+))?$ ]]; then
    _MD_LO="${BASH_REMATCH[1]}.${BASH_REMATCH[3]:-0}.${BASH_REMATCH[5]:-0}"
    _MD_HI="$(( BASH_REMATCH[1] + 1 )).0.0"
  elif [[ "${c}" =~ ^([0-9]+)\.([0-9]+)\.(\*|x-dev)$ ]]; then
    _MD_LO="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.0"
    _MD_HI="${BASH_REMATCH[1]}.$(( BASH_REMATCH[2] + 1 )).0"
  elif [[ "${c}" =~ ^([0-9]+)\.(\*|x-dev)$ ]]; then
    _MD_LO="${BASH_REMATCH[1]}.0.0"
    _MD_HI="$(( BASH_REMATCH[1] + 1 )).0.0"
  elif [[ "${c}" =~ ^=?([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    _MD_LO="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
    _MD_HI="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$(( BASH_REMATCH[3] + 1 ))"
  else
    return 1
  fi
}

# Print the latest stable drupal/core release in [lo, hi) from Composer's
# cached Packagist metadata for the project, or nothing. This is the only
# release list available offline: Composer writes it whenever it resolves
# drupal/core in the project (require, update), so it is as fresh as that.
_md_latest_cached_core() {
  local lo="$1" hi="$2" file
  file="${COMPOSER_CACHE_DIR:-${HOME}/.cache/composer}/repo/https---repo.packagist.org/provider-drupal~core.json"
  [ -f "${file}" ] || return 0
  jq -r '.packages["drupal/core"][]?.version // empty' "${file}" 2>/dev/null | awk -v lo="${lo}" -v hi="${hi}" '
    function cmp(a, b,   x, y, i) {
      split(a, x, "."); split(b, y, ".")
      for (i = 1; i <= 3; i++) {
        if (x[i] + 0 < y[i] + 0) return -1
        if (x[i] + 0 > y[i] + 0) return 1
      }
      return 0
    }
    /^[0-9]+\.[0-9]+\.[0-9]+$/ && cmp($0, lo) >= 0 && cmp($0, hi) < 0 {
      if (best == "" || cmp($0, best) > 0) best = $0
    }
    END { if (best != "") print best }'
}

# Print the local database as "<type> <version>", type being one of CI's
# _TARGET_DB_TYPE values (mysql, mariadb, pgsql, sqlite), or nothing when it
# can't be told. SIMPLETEST_DB pointing at SQLite wins (it is what phpunit
# uses); then DDEV_DATABASE ("mariadb:11.8", "mysql:8.0", "postgres:16");
# then the server itself.
_md_local_db() {
  local v
  if [[ "${SIMPLETEST_DB:-}" == sqlite:* ]]; then
    echo "sqlite -"
  elif [[ "${DDEV_DATABASE:-}" =~ ^([a-z]+):([0-9][0-9.]*) ]]; then
    case "${BASH_REMATCH[1]}" in
      postgres) echo "pgsql ${BASH_REMATCH[2]}" ;;
      *)        echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}" ;;
    esac
  elif command -v mysql >/dev/null 2>&1 \
      && v="$(mysql --connect-timeout=2 -N -B -e 'SELECT VERSION()' 2>/dev/null)" && [ -n "${v}" ]; then
    # "11.8.9-MariaDB-ubu2404-log" or "8.0.46".
    case "${v}" in
      *MariaDB*) echo "mariadb ${v%%-*}" ;;
      *)         echo "mysql ${v%%-*}" ;;
    esac
  elif command -v psql >/dev/null 2>&1 \
      && v="$(PGCONNECT_TIMEOUT=2 psql -tAc 'SHOW server_version' 2>/dev/null)" && [ -n "${v}" ]; then
    echo "pgsql ${v%% *}"
  fi
}

# Compare a database "<type> <version>" (as _md_local_db prints it) with
# CI's <type> and <version>: engine, then major version (not for SQLite).
# Prints "<here>|<there>" labels and returns 0 when they differ; returns 1
# when they match or the local one isn't known.
_md_db_diff() {
  local db="$1" ci_type="$2" ci_ver="$3" local_type local_ver here there
  local_type="${db%% *}"
  local_ver="${db#* }"
  [ -n "${local_type}" ] || return 1
  if [ "${local_type}" = "${ci_type}" ] \
      && { [ "${ci_type}" = "sqlite" ] || [ "${local_ver%%.*}" = "${ci_ver%%.*}" ]; }; then
    return 1
  fi
  here="$(_md_db_label "${local_type}")"
  there="$(_md_db_label "${ci_type}")"
  [ "${local_type}" = "sqlite" ] || here+=" ${local_ver}"
  [ "${ci_type}" = "sqlite" ] || there+=" ${ci_ver}"
  printf '%s|%s' "${here}" "${there}"
}

_md_db_label() {
  case "$1" in
    mysql)   echo "MySQL" ;;
    mariadb) echo "MariaDB" ;;
    pgsql)   echo "PostgreSQL" ;;
    sqlite)  echo "SQLite" ;;
    *)       echo "$1" ;;
  esac
}

# Print summary-style lines where the local PHP, Drupal core or database
# differ from what CI's current pipeline uses: "  ⚠  …" per difference. When
# upstream is unavailable, one "  -  … not compared …" line names what CI's
# versions are unknown for. Prints nothing when everything that can be
# compared matches. Call after ddev_module_developer_ci_versions_load.
#
# - PHP: major.minor of `php` against the current composer job's PHP_VERSION
#   (_TARGET_PHP unless the project overrides it).
# - Drupal core: \Drupal::VERSION from the project's vendor/autoload.php
#   against the current composer job's DRUPAL_CORE (CORE_STABLE): its
#   major.minor against the latest matching release in Composer's cache; with
#   no cached release list, whether its major.minor is in the constraint's
#   range. Skipped when the site has no Drupal.
# - Database (unless <with_db> is 0): engine, then major version, against
#   _TARGET_DB_TYPE / _TARGET_DB_VERSION. MariaDB and MySQL differ.
#
# With <build> 1 (`checks --fresh-current` ran the version-sensitive checks
# on the current build), PHP and core aren't compared, since the build has
# CI's by construction, and neither is the site's database, which no check
# used.
#
# Each <variant> after <ci yml> is a build whose phpunit ran (current for
# --fresh-current, and the variants): the database it used (see "The
# database a build's phpunit runs use" in variants.sh, which must be
# sourced) is compared with _TARGET_DB_TYPE / _TARGET_DB_VERSION as its
# phpunit job sees them, one line per difference, naming the builds.
#
# Usage: ddev_module_developer_env_warnings [<with_db:0|1>] [<build:0|1>] [<ci yml> <variant>...]
ddev_module_developer_env_warnings() {
  local with_db="${1:-1}" build="${2:-0}" yml="${3:-}" unknown=() info local_php="" local_core="" raw src
  local ci_php ci_core latest ci_type ci_ver db local_type local_ver lmm here there
  local unavailable="" names v key label
  local -a build_keys=()
  local -A build_names=()
  shift 3 2>/dev/null || shift "$#"
  [ "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS}" = "unavailable" ] && unavailable=1

  # One PHP process for both versions. Output from the autoloader (some
  # packages' files echo) is discarded.
  info="$(php -r '
    echo PHP_MAJOR_VERSION . "." . PHP_MINOR_VERSION, "\n";
    if (is_file($argv[1])) {
      ob_start();
      @include $argv[1];
      ob_end_clean();
      if (class_exists("Drupal")) { echo \Drupal::VERSION; }
    }
    echo "\n";' "${DDEV_APPROOT}/vendor/autoload.php" 2>/dev/null)"
  { read -r local_php; read -r local_core; } <<< "${info}"
  if [ "${build}" = "1" ]; then
    local_php=""
    local_core=""
  fi

  # PHP
  ci_php="$(ddev_module_developer_ci_versions_var current PHP_VERSION)"
  raw="$(_md_raw_var current PHP_VERSION)"
  case "${raw}" in '$_TARGET_PHP' | '${_TARGET_PHP}') src="_TARGET_PHP" ;; *) src="PHP_VERSION" ;; esac
  if [[ "${ci_php}" =~ ^([0-9]+\.[0-9]+) ]]; then
    ci_php="${BASH_REMATCH[1]}"
    if [ -n "${local_php}" ] && [ "${local_php}" != "${ci_php}" ]; then
      echo "  ⚠  PHP ${local_php} here; CI uses ${ci_php} (${src})"
    fi
  elif [ -n "${unavailable}" ] && [ "${build}" != "1" ]; then
    unknown+=("PHP")
  fi

  # Drupal core
  if [[ "${local_core}" =~ ^([0-9]+)\.([0-9]+) ]]; then
    lmm="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"
    ci_core="$(ddev_module_developer_ci_versions_var current DRUPAL_CORE)"
    raw="$(_md_raw_var current DRUPAL_CORE)"
    case "${raw}" in '$CORE_STABLE' | '${CORE_STABLE}') src="CORE_STABLE" ;; *) src="DRUPAL_CORE" ;; esac
    if [ -z "${ci_core}" ]; then
      [ -z "${unavailable}" ] || unknown+=("Drupal core")
    elif _md_constraint_range "${ci_core}"; then
      latest="$(_md_latest_cached_core "${_MD_LO}" "${_MD_HI}")"
      if [ -n "${latest}" ]; then
        if [ "${lmm}" != "$(echo "${latest}" | cut -d. -f1,2)" ]; then
          echo "  ⚠  Drupal core ${local_core} here; CI installs ${latest} (latest ${ci_core} release in Composer's cache; ${src})"
        fi
      elif [ "$(_md_ver_cmp "${lmm}.0" "$(echo "${_MD_LO}" | cut -d. -f1,2).0")" = "-1" ] \
          || [ "$(_md_ver_cmp "${lmm}.0" "${_MD_HI}")" != "-1" ]; then
        echo "  ⚠  Drupal core ${local_core} here; CI installs ${ci_core} (${src}; no release list cached by Composer, so compared by X.Y only)"
      fi
    fi
  fi

  # Database: the site's, then the builds'.
  if [ "${with_db}" = "1" ] && [ "${build}" != "1" ]; then
    ci_type="$(ddev_module_developer_ci_versions_var "" _TARGET_DB_TYPE)"
    ci_ver="$(ddev_module_developer_ci_versions_var "" _TARGET_DB_VERSION)"
    if [ -z "${ci_type}" ]; then
      [ -z "${unavailable}" ] || unknown+=("database")
    elif key="$(_md_db_diff "$(_md_local_db)" "${ci_type}" "${ci_ver}")"; then
      echo "  ⚠  Database ${key%%|*} here; CI uses ${key#*|} (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
    fi
  fi
  for v in "$@"; do
    ci_type="$(ddev_module_developer_variant_phpunit_var "${yml}" "${v}" _TARGET_DB_TYPE)"
    ci_ver="$(ddev_module_developer_variant_phpunit_var "${yml}" "${v}" _TARGET_DB_VERSION)"
    if [ -z "${ci_type}" ]; then
      if [ -n "${unavailable}" ]; then
        case " ${unknown[*]} " in *" database "*) ;; *) unknown+=("database") ;; esac
      fi
      continue
    fi
    key="$(_md_db_diff "$(ddev_module_developer_variant_db_kind "${yml}" "${v}")" "${ci_type}" "${ci_ver}")" || continue
    case "${v}" in max-php) label="max PHP" ;; *) label="${v//-/ }" ;; esac
    [ -n "${build_names[${key}]+x}" ] || build_keys+=("${key}")
    build_names["${key}"]+="${build_names[${key}]:+, }${label}"
  done
  for key in "${build_keys[@]}"; do
    names="${build_names[${key}]}"
    case "${names}" in
      *", "*) names="${names%, *} and ${names##*, } builds" ;;
      *)      names="${names} build" ;;
    esac
    echo "  ⚠  Database ${key%%|*} for the ${names}; CI uses ${key#*|} (_TARGET_DB_TYPE, _TARGET_DB_VERSION)"
  done

  if [ "${#unknown[@]}" -gt 0 ]; then
    names="${unknown[0]}"
    if [ "${#unknown[@]}" -eq 2 ]; then
      names+=" and ${unknown[1]}"
    elif [ "${#unknown[@]}" -eq 3 ]; then
      names+=", ${unknown[1]} and ${unknown[2]}"
    fi
    echo "  -  ${names} not compared with CI  (CI versions unknown — upstream files unavailable)"
  fi
}
