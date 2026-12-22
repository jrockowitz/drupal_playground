#!/usr/bin/env bash
#ddev-generated

# Shared initialization sourced by every command in commands/web/ as the first
# thing it does, before it reads "$@", applies defaults, or parses arguments:
#
#   # shellcheck source=../../module-developer/lib/init.sh
#   source /mnt/ddev_config/module-developer/lib/init.sh
#
# Because this file is sourced with no arguments, "$@" here is the *caller's*
# positional parameters, and the top-level `set --` below rewrites the caller's
# "$@" in place. A command therefore gets host-path normalization for free with a
# single source line, with no per-command boilerplate.
#
# init.sh normalizes absolute host-path arguments (see below), defines the shared
# .gitlab-ci.yml lookup and readers, and is the designated home for any future
# shared global utilities the commands need.

# Locations of the add-on's bundled files inside the container. Provided as a
# convenience for commands and future helpers; overridable for testing.
: "${DDEV_MODULE_DEVELOPER_DIR:=/mnt/ddev_config/module-developer}"
: "${DDEV_MODULE_DEVELOPER_CONFIG_DIR:=${DDEV_MODULE_DEVELOPER_DIR}/config}"

# Convert absolute host-path arguments into their in-container equivalents.
#
# Commands run with `## HostWorkingDir: true`, which maps the host's current
# working directory into the container, but arguments are passed through verbatim:
# an absolute *host* path (e.g. /Users/me/Sites/project/web/modules/custom/foo)
# arrives inside the container unchanged and does not resolve, because the project
# is mounted at ${DDEV_APPROOT} (/var/www/html).
#
# This rewrites such arguments so callers — IDE external tools, file watchers, AI
# agents — can pass absolute host paths. The host project root is NOT known inside
# the container (DDEV exposes only the container ${DDEV_APPROOT}, never the host
# path), so a precise prefix swap is impossible. Instead this is host-root agnostic:
# it strips leading path components until the remainder resolves under
# ${DDEV_APPROOT}, matching the longest (most specific) resolvable suffix. This
# covers paths anywhere in the project (web/modules/..., top-level recipes/..., etc.).
#
# The rewrite is a no-op for relative arguments, flags, absolute paths that already
# exist in the container, and absolute paths whose tail does not resolve under
# ${DDEV_APPROOT}.
#
# Known limitations:
#   - Glob wildcards: arguments like /abs/path/**/*.css are left untouched because
#     the existence test cannot match a glob; pass those relative to the project root.
#   - Coincidental suffixes: because the match is by suffix, an absolute path that
#     does not exist in the container but whose trailing component happens to equal a
#     top-level project entry (e.g. /unrelated/web matches the docroot "web") is
#     rewritten to that entry rather than passed through. Longest-match minimizes
#     this, but for paths that are not inside the project, pass them relative or cd
#     to them instead of passing an unrelated absolute path.
#
# The rewritten argument list is returned in the
# DDEV_MODULE_DEVELOPER_NORMALIZED_ARGS array, which is unset after use below so it
# does not linger in the command's shell. (DDEV_MODULE_DEVELOPER_DIR/CONFIG_DIR are
# plain, unexported shell variables, so they are not inherited by the tool process.)
ddev_module_developer_normalize_host_paths() {
  DDEV_MODULE_DEVELOPER_NORMALIZED_ARGS=()

  local arg rel
  for arg in "$@"; do
    if [ "${arg#/}" != "${arg}" ] && [ ! -e "${arg}" ]; then
      rel="${arg}"
      while [ "${rel#*/}" != "${rel}" ]; do
        rel="${rel#*/}"
        if [ -e "${DDEV_APPROOT}/${rel}" ]; then
          arg="${DDEV_APPROOT}/${rel}"
          break
        fi
      done
    fi

    DDEV_MODULE_DEVELOPER_NORMALIZED_ARGS+=("${arg}")
  done
}

# ---------------------------------------------------------------------------
# .gitlab-ci.yml lookup and readers
# ---------------------------------------------------------------------------
#
# The "active" .gitlab-ci.yml for a path is the first one found walking up from
# that path, stopping at ${DDEV_APPROOT}. Only that one file is read; it is
# never merged with a .gitlab-ci.yml further up (e.g. the project root's). So a
# module's own CI settings win, and the project root's file applies only when
# the module has none.
#
# Values are read with yq (mikefarah v4, shipped in the ddev-webserver image),
# so quoting, trailing comments, the `NAME: {value: ..., description: ...}`
# form and GitLab's `!reference [...]` tags are all handled like YAML, and a
# variable set under a job is never mistaken for a top-level one.

# Print the path of the active .gitlab-ci.yml for a starting path, or nothing.
#
# Usage: ddev_module_developer_find_ci_yml [<path>]   (default: .)
#
# - A file starts from its directory.
# - A path that doesn't exist (a glob such as web/modules/foo/**/*.css) starts
#   from its longest existing leading directory.
# - A start outside ${DDEV_APPROOT} finds nothing.
# - A file yq can't parse is reported on stderr and treated as absent; the walk
#   does not continue past it.
ddev_module_developer_find_ci_yml() {
  local start="${1:-.}" dir root

  while [ ! -e "${start}" ]; do
    case "${start}" in
      */*) start="${start%/*}"; [ -n "${start}" ] || start="/" ;;
      *)   start="." ;;
    esac
  done
  [ -d "${start}" ] || start="$(dirname "${start}")"

  dir="$(cd "${start}" 2>/dev/null && pwd)" || return 0
  root="$(cd "${DDEV_APPROOT}" 2>/dev/null && pwd)" || return 0
  case "${dir}/" in
    "${root}/"*) ;;
    *) return 0 ;;
  esac

  while :; do
    if [ -f "${dir}/.gitlab-ci.yml" ]; then
      if ! command -v yq >/dev/null 2>&1; then
        echo "Warning: yq is not installed; ignoring ${dir}/.gitlab-ci.yml. Run 'ddev restart'." >&2
      elif ! yq 'true' "${dir}/.gitlab-ci.yml" >/dev/null 2>&1; then
        echo "Warning: ${dir}/.gitlab-ci.yml could not be parsed as YAML; its CI settings are ignored." >&2
      else
        printf '%s\n' "${dir}/.gitlab-ci.yml"
      fi
      return 0
    fi
    [ "${dir}" = "${root}" ] && return 0
    dir="${dir%/*}"
  done
}

# Print the active .gitlab-ci.yml for a command's arguments: the first argument
# that isn't a flag is the starting path, else the current directory.
#
# Usage: ddev_module_developer_find_ci_yml_for_args "$@"
ddev_module_developer_find_ci_yml_for_args() {
  local arg
  for arg in "$@"; do
    case "${arg}" in
      -*) ;;
      *) ddev_module_developer_find_ci_yml "${arg}"; return ;;
    esac
  done
  ddev_module_developer_find_ci_yml .
}

# yq filter shared by the variable readers: unwrap the `{value: ...}` form and
# print only scalars (nothing for absent, null, maps or sequences).
_DDEV_MODULE_DEVELOPER_YQ_VALUE='if tag == "!!map" then .value else . end | select(. != null and tag != "!!map" and tag != "!!seq")'

# yq filter shared by the bulk readers: "NAME<TAB>value" per entry of a
# `variables:` map, plain scalars only.
_DDEV_MODULE_DEVELOPER_YQ_ENTRIES='
  (. // {}) | select(tag == "!!map") | to_entries | .[]
  | .key as $k
  | (.value | (if tag == "!!map" then .value else . end)) as $v
  | select(
      ($v | tag) == "!!str" or ($v | tag) == "!!int" or ($v | tag) == "!!float"
      or ($v | tag) == "!!bool" or ($v | tag) == "!!null")
  | (if $v == null then "" else ($v | tostring) end) as $s
  | select(($s | test("\n")) | not)
  | $k + "\t" + $s'

# Print a top-level variable's value from a .gitlab-ci.yml, or nothing.
#
# Usage: ddev_module_developer_ci_var <file> <NAME>
# <file> may be empty (no active file), which prints nothing.
ddev_module_developer_ci_var() {
  local file="${1}" name="${2}"
  [ -n "${file}" ] && [ -f "${file}" ] || return 0
  MD_YQ_NAME="${name}" yq \
    ".variables[strenv(MD_YQ_NAME)] | ${_DDEV_MODULE_DEVELOPER_YQ_VALUE}" \
    "${file}" 2>/dev/null
}

# Print a job-scoped variable's value, or nothing.
#
# Usage: ddev_module_developer_ci_job_var <file> <job> <NAME>
# <job> is the job key exactly as written, e.g. "phpunit (previous minor)".
ddev_module_developer_ci_job_var() {
  local file="${1}" job="${2}" name="${3}"
  [ -n "${file}" ] && [ -f "${file}" ] || return 0
  MD_YQ_JOB="${job}" MD_YQ_NAME="${name}" yq \
    ".[strenv(MD_YQ_JOB)].variables[strenv(MD_YQ_NAME)] | ${_DDEV_MODULE_DEVELOPER_YQ_VALUE}" \
    "${file}" 2>/dev/null
}

# Print a job's `allow_failure:` value (`true` / `false`), or nothing when the
# job or key is absent. The `allow_failure: {exit_codes: ...}` form is not a
# scalar and prints nothing.
#
# Usage: ddev_module_developer_ci_job_allow_failure <file> <job>
ddev_module_developer_ci_job_allow_failure() {
  local file="${1}" job="${2}"
  [ -n "${file}" ] && [ -f "${file}" ] || return 0
  MD_YQ_JOB="${job}" yq \
    '.[strenv(MD_YQ_JOB)].allow_failure | select(. != null and tag != "!!map" and tag != "!!seq")' \
    "${file}" 2>/dev/null
}

# Print "NAME<TAB>value" for every top-level variable, one per line.
# Same unwrapping as ddev_module_developer_ci_var; only plain scalars
# (string, number, bool, null as empty) are printed, so `!reference` values,
# maps, sequences and multi-line values are skipped.
#
# Usage: ddev_module_developer_ci_vars <file>
ddev_module_developer_ci_vars() {
  local file="${1}"
  [ -n "${file}" ] && [ -f "${file}" ] || return 0
  yq -r ".variables | ${_DDEV_MODULE_DEVELOPER_YQ_ENTRIES}" "${file}" 2>/dev/null
}

# Print "NAME<TAB>value" for every variable set under a job, as
# ddev_module_developer_ci_vars does for the top level.
#
# Usage: ddev_module_developer_ci_job_vars <file> <job>
ddev_module_developer_ci_job_vars() {
  local file="${1}" job="${2}"
  [ -n "${file}" ] && [ -f "${file}" ] || return 0
  MD_YQ_JOB="${job}" yq -r ".[strenv(MD_YQ_JOB)].variables | ${_DDEV_MODULE_DEVELOPER_YQ_ENTRIES}" "${file}" 2>/dev/null
}

# Print "project|ref|remote" for each `include:` entry (the list, single-map
# and string forms; a string is a `remote:`). Absent keys print as empty. "|"
# rather than a tab, because `read` collapses empty tab-separated fields.
#
# Usage: ddev_module_developer_ci_includes <file>
ddev_module_developer_ci_includes() {
  local file="${1}"
  [ -n "${file}" ] && [ -f "${file}" ] || return 0
  yq -r '
    .include | select(. != null)
    | (if tag == "!!seq" then .[] else . end)
    | (if tag == "!!str" then {"remote": .} else . end)
    | select(tag == "!!map")
    | ((.project // "") | tostring) + "|" + ((.ref // "") | tostring) + "|" + ((.remote // "") | tostring)
  ' "${file}" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Drupal core installed from dist
# ---------------------------------------------------------------------------

# Return 0 when the site's core/tests directory is missing because drupal/core
# was installed from its Composer dist package. From Drupal 12, dist packages
# leave out test files (core issue #3067979), so there is no
# core/tests/bootstrap.php and no KernelTestBase. Drupal GitLab CI installs
# core from source for this reason.
#
# Usage: ddev_module_developer_core_tests_from_dist
ddev_module_developer_core_tests_from_dist() {
  local core="${DDEV_APPROOT}/${DDEV_DOCROOT:-web}/core"
  local installed="${DDEV_APPROOT}/vendor/composer/installed.json"
  [ -d "${core}" ] && [ ! -d "${core}/tests" ] && [ -f "${installed}" ] || return 1
  [ "$(jq -r '(.packages? // .)[]? | select(.name? == "drupal/core") | .["installation-source"] // empty' \
    "${installed}" 2>/dev/null)" = "dist" ]
}

# ---------------------------------------------------------------------------
# The Drupal root: the site, or a variant build
# ---------------------------------------------------------------------------
#
# parallel-lint, phpstan and phpunit read two settings:
#   MODULE_DEVELOPER_DRUPAL_ROOT  the codebase to run against: unset, empty or
#                                 ${DDEV_APPROOT} for the site; otherwise a
#                                 variant build (`ddev variants run` sets it)
#   MODULE_DEVELOPER_PHP          the PHP to run the tool with: a version
#                                 (8.3 → php8.3) or a command or path. For a
#                                 build, it defaults to the build's PHP; for
#                                 the site, to the tool's own shebang.

# Print the full path of the PHP command for a MODULE_DEVELOPER_PHP value, or
# say on stderr that it isn't in the container and return 1.
#
# Usage: ddev_module_developer_php_cmd <8.3 | php8.3 | /path/to/php>
ddev_module_developer_php_cmd() {
  local cmd="$1"
  case "${cmd}" in
    [0-9]*) cmd="php${cmd}" ;;
  esac
  if ! command -v "${cmd}" 2>/dev/null; then
    echo "MODULE_DEVELOPER_PHP is ${1}, and ${cmd} isn't in the web container." >&2
    return 1
  fi
}

# Resolve MODULE_DEVELOPER_DRUPAL_ROOT and MODULE_DEVELOPER_PHP. For the
# site, DDEV_MODULE_DEVELOPER_BUILD is empty and DDEV_MODULE_DEVELOPER_PHP_CMD
# is the MODULE_DEVELOPER_PHP command, or empty. For a build, see
# ddev_module_developer_variant_use in variants.sh, which this sources.
# Returns 1 (having said why) when the build can't be used.
#
# Usage: ddev_module_developer_drupal_root || exit 1
ddev_module_developer_drupal_root() {
  local root="${MODULE_DEVELOPER_DRUPAL_ROOT:-}"
  DDEV_MODULE_DEVELOPER_BUILD=""
  DDEV_MODULE_DEVELOPER_PHP_CMD=""
  if [ -z "${root}" ] || [ "$(realpath -m "${root}")" = "$(realpath -m "${DDEV_APPROOT}")" ]; then
    if [ -n "${MODULE_DEVELOPER_PHP:-}" ]; then
      DDEV_MODULE_DEVELOPER_PHP_CMD="$(ddev_module_developer_php_cmd "${MODULE_DEVELOPER_PHP}")" || return 1
    fi
    return 0
  fi
  # shellcheck source=ci-versions.sh
  source "${DDEV_MODULE_DEVELOPER_DIR}/lib/ci-versions.sh"
  # shellcheck source=variants.sh
  source "${DDEV_MODULE_DEVELOPER_DIR}/lib/variants.sh"
  ddev_module_developer_variant_use "${root}"
}

# ---------------------------------------------------------------------------
# APCu for PHPUnit
# ---------------------------------------------------------------------------
#
# CI's PHP images (drupalci-environments php-<V>-ubuntu-apache) load APCu and
# set apc.enable_cli = 1 (conf/php/php-cli.ini). The web container loads it
# with apc.enable_cli = 0, so in a test's own process core's
# ChainedFastBackend (cache.config, cache.bootstrap, cache.discovery) skips
# its APCu layer here and uses it in CI. A FunctionalJavascript test that
# reads config in the test process after browser requests changed it, without
# refreshVariables(), then passes here and fails in CI. So phpunit runs
# PHPUnit (and run-tests.sh, whose child processes inherit it) with
# php-apcu/module-developer-apcu.ini added to PHP_INI_SCAN_DIR. An empty
# entry is PHP's own scan directory, so ":<dir>" keeps each PHP's conf.d. The
# build's built-in server (cli-server SAPI, which apc.enable_cli doesn't
# govern) and DDEV's php-fpm already have APCu on, as CI's Apache does.
# MODULE_DEVELOPER_PHPUNIT_APCU=0 leaves PHP as it is.

# Print APCu's state in <php>: on (enabled for the CLI), off (loaded, not
# enabled for the CLI), missing (not loaded), or nothing when <php> can't say.
# The last line is read: the tests' PHP shims print one of their own first.
#
# Usage: ddev_module_developer_apcu_state <php command>
ddev_module_developer_apcu_state() {
  "$1" -r 'echo extension_loaded("apcu") ? (ini_get("apc.enabled") && ini_get("apc.enable_cli") ? "on" : "off") : "missing", "\n";' \
    2>/dev/null | tail -n 1
}

# Export PHP_INI_SCAN_DIR with the add-on's APCu ini after what it holds, when
# APCu is loaded in <php> but off for the CLI, unless
# MODULE_DEVELOPER_PHPUNIT_APCU is "0". Never adds a setting PHP can't load.
#
# Usage: ddev_module_developer_phpunit_apcu <php command>
ddev_module_developer_phpunit_apcu() {
  local dir="${DDEV_MODULE_DEVELOPER_DIR}/php-apcu"
  [ "${MODULE_DEVELOPER_PHPUNIT_APCU:-1}" != "0" ] || return 0
  [ -f "${dir}/module-developer-apcu.ini" ] || return 0
  case ":${PHP_INI_SCAN_DIR:-}:" in *":${dir}:"*) return 0 ;; esac
  [ "$(ddev_module_developer_apcu_state "$1")" = "off" ] || return 0
  export PHP_INI_SCAN_DIR="${PHP_INI_SCAN_DIR:-}:${dir}"
}

# Print an environment line (as `checks` words them) for each way PHPUnit
# runs, or ran, without APCu for the CLI where CI has it: APCu not loaded in
# its PHP, or off with MODULE_DEVELOPER_PHPUNIT_APCU=0. Each <run> is
# <name>|<php command>, <name> being site or a build's variant; runs with the
# same difference share a line.
#
# Usage: ddev_module_developer_apcu_lines <run>…
ddev_module_developer_apcu_lines() {
  local run name php state key label
  local -a keys=()
  local -A names=()
  for run in "$@"; do
    name="${run%%|*}"
    php="${run#*|}"
    [ -n "${php}" ] || continue
    state="$(ddev_module_developer_apcu_state "${php}")"
    case "${state}" in
      missing) key="isn't loaded in $(basename "${php}")|" ;;
      off) [ "${MODULE_DEVELOPER_PHPUNIT_APCU:-1}" = "0" ] || continue
        key="off|, as MODULE_DEVELOPER_PHPUNIT_APCU is \"0\"" ;;
      *) continue ;;
    esac
    case "${name}" in
      site) label="the site's" ;;
      max-php) label="the max PHP build's" ;;
      *) label="the ${name//-/ } build's" ;;
    esac
    [ -n "${names[${key}]+x}" ] || keys+=("${key}")
    names["${key}"]+="${names[${key}]:+, }${label}"
  done
  for key in "${keys[@]}"; do
    label="${names[${key}]}"
    case "${label}" in *", "*) label="${label%, *} and ${label##*, }" ;; esac
    echo "  ⚠  APCu ${key%%|*} for ${label} PHPUnit here${key#*|}; CI's PHP has it on (apc.enable_cli=1)"
  done
}

# Print the module root for a path: its git repository's top level when that
# is below ${DDEV_APPROOT} (CI builds the repository), else the outermost
# directory between the path and ${DDEV_APPROOT} with a top-level *.info.yml or
# recipe.yml. Returns 1 when there is none.
#
# Usage: ddev_module_developer_module_root [<path>]
ddev_module_developer_module_root() {
  local start="${1:-.}" dir root top d found=""
  [ -d "${start}" ] || start="$(dirname "${start}")"
  dir="$(cd "${start}" 2>/dev/null && pwd -P)" || return 1
  root="$(cd "${DDEV_APPROOT}" 2>/dev/null && pwd -P)" || return 1
  case "${dir}/" in
    "${root}/"?*) ;;
    *) return 1 ;;
  esac

  top="$(git -C "${dir}" rev-parse --show-toplevel 2>/dev/null)"
  case "${top}/" in
    "${root}/"?*) printf '%s\n' "${top}"; return 0 ;;
  esac

  d="${dir}"
  while [ "${d}" != "${root}" ]; do
    if [ -f "${d}/recipe.yml" ] || compgen -G "${d}/*.info.yml" >/dev/null; then
      found="${d}"
    fi
    d="${d%/*}"
  done
  [ -n "${found}" ] || return 1
  printf '%s\n' "${found}"
}

# Print the PHP_CodeSniffer standard `phpcs` and `phpcbf` use for <args>, as
# a file path, or nothing when the arguments choose one (--standard). CI's
# phpcs job uses the module's own config, else the templates'
# assets/phpcs.xml.dist; the site root's config, which CI never sees, is kept
# between the two (maintainer's choice):
# 1. the module root's .phpcs.xml, phpcs.xml, .phpcs.xml.dist or
#    phpcs.xml.dist (phpcs's own order), for the first existing path argument,
#    else the current directory;
# 2. the site root's, in the same order;
# 3. assets/phpcs.xml.dist for the resolved templates ref, cached in the
#    volume (ddev_module_developer_ci_asset);
# 4. the add-on's copy of it, with a note on stderr, when 3 can't be had.
# Needs ddev_module_developer_ci_versions_ensure first.
#
# Usage: ddev_module_developer_phpcs_standard [<args>...]
ddev_module_developer_phpcs_standard() {
  local arg start="" root name file
  for arg in "$@"; do
    case "${arg}" in
      --standard | --standard=*) return 0 ;;
      -*) continue ;;
    esac
    if [ -z "${start}" ] && [ -e "${arg}" ]; then start="${arg}"; fi
  done
  if root="$(ddev_module_developer_module_root "${start:-.}")"; then
    for name in .phpcs.xml phpcs.xml .phpcs.xml.dist phpcs.xml.dist; do
      if [ -f "${root}/${name}" ]; then printf '%s\n' "${root}/${name}"; return 0; fi
    done
  fi
  for name in .phpcs.xml phpcs.xml .phpcs.xml.dist phpcs.xml.dist; do
    if [ -f "${DDEV_APPROOT}/${name}" ]; then printf '%s\n' "${DDEV_APPROOT}/${name}"; return 0; fi
  done
  if file="$(ddev_module_developer_ci_asset phpcs.xml.dist)"; then
    printf '%s\n' "${file}"
    return 0
  fi
  echo "Note: the Drupal GitLab Templates' assets/phpcs.xml.dist couldn't be downloaded and isn't cached; using the add-on's copy of it." >&2
  printf '%s\n' "${DDEV_MODULE_DEVELOPER_CONFIG_DIR}/phpcs.xml"
}

# Make CI's variables for <ci yml> available (ci-versions.sh, with the
# templates' upstream files from the cache or a download), unless they are
# already loaded (a build's setup loads them). Downloads give up quickly (2s
# to connect, 10s in all). Afterwards ddev_module_developer_ci_tool_var
# resolves a variable as a CI job sees it.
#
# Usage: ddev_module_developer_ci_versions_ensure <ci yml>
ddev_module_developer_ci_versions_ensure() {
  [ -z "${DDEV_MODULE_DEVELOPER_UPSTREAM_STATUS:-}" ] || return 0
  if ! declare -F ddev_module_developer_ci_versions_load >/dev/null; then
    # shellcheck source=ci-versions.sh
    source "${DDEV_MODULE_DEVELOPER_DIR}/lib/ci-versions.sh"
  fi
  : "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:=2}" "${DDEV_MODULE_DEVELOPER_MAX_TIME:=10}"
  ddev_module_developer_ci_versions_load "$1"
}

# ---------------------------------------------------------------------------
# Environment warnings after a standalone run
# ---------------------------------------------------------------------------
#
# `ddev checks` compares the local PHP, Drupal core, database and
# PHP_CodeSniffer with CI's (ddev_module_developer_env_warnings). A command
# run on its own prints the lines that matter to its tool after the run, on
# stderr, only when stderr is a terminal (runs from IDEs, agents and pipes
# are unchanged), not against a build (CI's versions by construction), not
# with MODULE_DEVELOPER_ENV_WARNINGS=0, and not under `checks` or
# `checks-fixes` (DDEV_MODULE_DEVELOPER_ENV_QUIET), which print their own.

# Declare the lines a command's run gets: <parts> is a space-separated list of
# php, core, db, phpcs and apcu (the site's PHPUnit's APCu); <args> are the
# command's arguments, whose first existing non-flag one (else the current
# directory) chooses the .gitlab-ci.yml and module root, as the tools do.
#
# Usage: ddev_module_developer_env_for "<parts>" "$@"
ddev_module_developer_env_for() {
  local arg
  DDEV_MODULE_DEVELOPER_ENV_PARTS="$1"
  DDEV_MODULE_DEVELOPER_ENV_PATH="."
  shift
  for arg in "$@"; do
    case "${arg}" in
      -*) ;;
      *) if [ -e "${arg}" ]; then DDEV_MODULE_DEVELOPER_ENV_PATH="${arg}"; break; fi ;;
    esac
  done
}

# Return 0 when the lines are due (see above).
ddev_module_developer_env_due() {
  [ -n "${DDEV_MODULE_DEVELOPER_ENV_PARTS:-}" ] && [ -t 2 ] \
    && [ -z "${DDEV_MODULE_DEVELOPER_ENV_QUIET:-}" ] && [ -z "${DDEV_MODULE_DEVELOPER_BUILD:-}" ] \
    && [ "${MODULE_DEVELOPER_ENV_WARNINGS:-1}" != "0" ]
}

# Print the environment lines for <parts> (php, core, db, phpcs, apcu) and the
# code at <path>, as `checks` words them. Nothing when everything matches.
#
# Usage: ddev_module_developer_env_lines "<parts>" <path>
ddev_module_developer_env_lines() {
  local parts=" $1 " path="$2" yml root line with_db=0
  yml="$(ddev_module_developer_find_ci_yml "${path}")"
  ddev_module_developer_ci_versions_ensure "${yml}"
  [[ ${parts} != *" db "* ]] || with_db=1
  if [[ ${parts} == *" php "* || ${parts} == *" core "* || ${parts} == *" db "* ]]; then
    while IFS= read -r line; do
      case "${line}" in
        "  ⚠  PHP "*) [[ ${parts} == *" php "* ]] || continue ;;
        "  ⚠  Drupal core "*) [[ ${parts} == *" core "* ]] || continue ;;
      esac
      printf '%s\n' "${line}"
    done < <(ddev_module_developer_env_warnings "${with_db}" 0 2>/dev/null)
  fi
  # PHP_CodeSniffer and Coder against the current build's, as `checks` does.
  if [[ ${parts} == *" phpcs "* ]] && root="$(ddev_module_developer_module_root "${path}")"; then
    # shellcheck source=variants.sh
    source "${DDEV_MODULE_DEVELOPER_DIR}/lib/variants.sh"
    yml="$(ddev_module_developer_find_ci_yml "${root}")"
    ddev_module_developer_ci_versions_load "${yml}"
    ddev_module_developer_variants_project "${root}"
    line="$(ddev_module_developer_phpcs_versions_line 2>/dev/null)"
    [ -z "${line}" ] || printf '%s\n' "${line}"
  fi
  # APCu in the PHP the site's PHPUnit runs on (MODULE_DEVELOPER_PHP, else the
  # shebang's php).
  if [[ ${parts} == *" apcu "* ]]; then
    ddev_module_developer_apcu_lines "site|${DDEV_MODULE_DEVELOPER_PHP_CMD:-php}"
  fi
}

# Print the declared lines on stderr when they are due, under the heading
# `checks` uses. Nothing when everything matches.
ddev_module_developer_env_report() {
  ddev_module_developer_env_due || return 0
  local lines=()
  mapfile -t lines < <(ddev_module_developer_env_lines "${DDEV_MODULE_DEVELOPER_ENV_PARTS}" "${DDEV_MODULE_DEVELOPER_ENV_PATH}")
  [ "${#lines[@]}" -gt 0 ] || return 0
  {
    printf "\n── %s ─────────────────────────────────────────────\n" "Environment vs CI"
    printf '%s\n' "${lines[@]}"
    case "${lines[*]}" in
      *⚠*) printf "  Local results may differ from CI. MODULE_DEVELOPER_ENV_WARNINGS=0 hides this.\n" ;;
    esac
  } >&2
}

# Run <command> and exit with its exit code, after the declared lines when
# they are due; otherwise exec it, as the commands always did.
#
# Usage: ddev_module_developer_exec <command> [<args>…]
ddev_module_developer_exec() {
  ddev_module_developer_env_due || exec "$@"
  local rc=0
  "$@" || rc=$?
  ddev_module_developer_env_report
  exit "${rc}"
}

# Exit with <rc>, after the declared lines when they are due.
#
# Usage: ddev_module_developer_exit <rc>
ddev_module_developer_exit() {
  local rc="$1"
  ddev_module_developer_env_report
  exit "${rc}"
}

# Translate path arguments into the build (after ddev_module_developer_drupal_root
# found one). An existing path inside the live module root becomes the same
# path in the build's module folder, whose entries link back to the live
# source, when it exists there. Another existing path becomes absolute, so it
# still resolves after the command changes directory. Flags and paths that
# don't exist (globs, phpstan subcommands) are left alone. The result is in
# DDEV_MODULE_DEVELOPER_BUILD_ARGS.
#
# Usage: ddev_module_developer_build_paths "$@"
ddev_module_developer_build_paths() {
  local arg abs src new
  DDEV_MODULE_DEVELOPER_BUILD_ARGS=()
  src="$(realpath -m "${DDEV_MODULE_DEVELOPER_BUILD_SOURCE}")"
  for arg in "$@"; do
    new="${arg}"
    case "${arg}" in
      -*) ;;
      *)
        if [ -e "${arg}" ] || [ -L "${arg}" ]; then
          abs="$(realpath -m "${arg}")"
          new="$(realpath -s -m "${arg}")"
          if [ "${abs}" = "${src}" ]; then
            new="${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}"
          elif [ "${abs#"${src}"/}" != "${abs}" ]; then
            if [ -e "${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}/${abs#"${src}"/}" ]; then
              new="${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}/${abs#"${src}"/}"
            fi
          fi
        fi
        ;;
    esac
    DDEV_MODULE_DEVELOPER_BUILD_ARGS+=("${new}")
  done
}

# Return 0 when <arg> is an option of <tool> (phpstan or phpunit) that takes
# its value as the next word (`-c phpstan.neon`, `--log-junit junit.xml`), so
# that word isn't a path to analyse or test. `--option=value` is one word and
# needs nothing. PHPUnit 9 to 12's and PHPStan 1 and 2's options; phpstan's
# --generate-baseline takes the next word too when it isn't a flag, as
# Symfony Console reads an optional value.
#
# Usage: ddev_module_developer_takes_value <tool> <arg>
ddev_module_developer_takes_value() {
  case "$1:$2" in
    phpunit:-c | phpunit:-d | phpunit:--configuration | phpunit:--bootstrap | \
    phpunit:--filter | phpunit:--exclude-filter | phpunit:--group | \
    phpunit:--exclude-group | phpunit:--covers | phpunit:--uses | \
    phpunit:--requires-php-extension | phpunit:--testsuite | \
    phpunit:--exclude-testsuite | phpunit:--test-suffix | phpunit:--test-files-file | \
    phpunit:--log-junit | phpunit:--log-teamcity | phpunit:--log-otr | \
    phpunit:--log-events-text | phpunit:--log-events-verbose-text | \
    phpunit:--testdox-html | phpunit:--testdox-text | phpunit:--list-tests-xml | \
    phpunit:--coverage-clover | phpunit:--coverage-cobertura | \
    phpunit:--coverage-crap4j | phpunit:--coverage-html | phpunit:--coverage-php | \
    phpunit:--coverage-xml | phpunit:--coverage-filter | phpunit:--cache-directory | \
    phpunit:--cache-result-file | phpunit:--include-path | phpunit:--order-by | \
    phpunit:--random-order-seed | phpunit:--columns | phpunit:--extension | \
    phpunit:--generate-baseline | phpunit:--use-baseline | phpunit:--atleast-version | \
    phpunit:--printer | phpunit:--loader | phpunit:--repeat | phpunit:--whitelist | \
    phpunit:--dump-xdebug-filter | \
    phpstan:-c | phpstan:--configuration | phpstan:-l | phpstan:--level | \
    phpstan:-a | phpstan:--autoload-file | phpstan:--error-format | \
    phpstan:--memory-limit | phpstan:-b | phpstan:--generate-baseline | \
    phpstan:--tmp-file | phpstan:--instead-of)
      return 0 ;;
  esac
  return 1
}

# Return 0 when an argument (not a flag, nor the value of one of <tool>'s
# options that take the next word) is an existing path.
#
# Usage: ddev_module_developer_has_path_arg [--tool=<tool>] "$@"
ddev_module_developer_has_path_arg() {
  local arg tool="" value=0
  case "${1:-}" in
    --tool=*) tool="${1#--tool=}"; shift ;;
  esac
  for arg in "$@"; do
    if [ "${value}" = "1" ]; then
      value=0
      # phpstan's --generate-baseline only takes a word that isn't a flag.
      case "${arg}" in
        -*) ;;
        *) continue ;;
      esac
    fi
    case "${arg}" in
      -*) [ -z "${tool}" ] || ! ddev_module_developer_takes_value "${tool}" "${arg}" || value=1 ;;
      *) { [ -e "${arg}" ] || [ -L "${arg}" ]; } && return 0 ;;
    esac
  done
  return 1
}

# Return 0 when a run of <tool> (phpstan, with its subcommand first, or
# phpunit) with <args> gets the default path: CI always passes the module
# (phpstan's `analyze .`, phpunit's $DRUPAL_PROJECT_FOLDER or run-tests.sh's
# --directory), so a run with only flags gets the path a run without
# arguments gets. Not when an argument is a path already, nor when the
# arguments choose what runs some other way or run nothing: phpstan's other
# subcommands, --version and --help; phpunit's --testsuite (a path would make
# PHPUnit ignore it), --list-suites and the options that only print or write
# something. The caller decides the path (and, on the site, that the current
# directory is in a module).
#
# Usage: ddev_module_developer_needs_default_path <tool> <args>
ddev_module_developer_needs_default_path() {
  local tool="$1" arg
  shift
  if [ "${tool}" = "phpstan" ]; then
    case "${1:-}" in
      analyse | analyze) ;;
      *) return 1 ;;
    esac
    shift
  fi
  for arg in "$@"; do
    case "${tool}:${arg}" in
      *:--version | *:--help | *:-h | phpstan:-V | \
      phpunit:--testsuite | phpunit:--testsuite=* | phpunit:--exclude-testsuite | \
      phpunit:--exclude-testsuite=* | phpunit:--list-suites | phpunit:--check-version | \
      phpunit:--atleast-version | phpunit:--atleast-version=* | \
      phpunit:--generate-configuration | phpunit:--migrate-configuration | \
      phpunit:--warm-coverage-cache)
        return 1 ;;
    esac
  done
  ! ddev_module_developer_has_path_arg --tool="${tool}" "$@"
}

# Print the path a build run uses when none is given: the current directory
# translated into the build when it is inside the module, else the module's
# folder in the build (CI's $DRUPAL_PROJECT_FOLDER).
ddev_module_developer_build_default_path() {
  ddev_module_developer_build_paths .
  case "${DDEV_MODULE_DEVELOPER_BUILD_ARGS[0]}" in
    "${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}" | "${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}"/*)
      printf '%s\n' "${DDEV_MODULE_DEVELOPER_BUILD_ARGS[0]}" ;;
    *) printf '%s\n' "${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}" ;;
  esac
}

# ---------------------------------------------------------------------------
# Test types a variant build can run
# ---------------------------------------------------------------------------
#
# phpunit serves a build with PHP's built-in server for the length of a run,
# so every test type runs against it, except FunctionalJavascript when no
# WebDriver answers: those need a browser, which the Selenium add-on
# (ddev/ddev-selenium-standalone-chrome) provides. Symlinks are followed, as
# a build's module folder is made of them. vendor/, node_modules/ and .git/
# are skipped.

# Return 0 when the WebDriver in the web container's
# MINK_DRIVER_ARGS_WEBDRIVER (its third element, the URL) answers <url>/status
# within 2 seconds. Sets DDEV_MODULE_DEVELOPER_WEBDRIVER_URL to that URL (empty
# when the variable is unset or has none) and DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY
# to why FunctionalJavascript tests can't run (empty when they can). Checked
# once per process.
#
# Usage: ddev_module_developer_webdriver
ddev_module_developer_webdriver() {
  if [ -z "${DDEV_MODULE_DEVELOPER_WEBDRIVER_CHECKED:-}" ]; then
    DDEV_MODULE_DEVELOPER_WEBDRIVER_CHECKED=1
    DDEV_MODULE_DEVELOPER_WEBDRIVER_URL=""
    DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY=""
    if [ -n "${MINK_DRIVER_ARGS_WEBDRIVER:-}" ]; then
      DDEV_MODULE_DEVELOPER_WEBDRIVER_URL="$(printf '%s' "${MINK_DRIVER_ARGS_WEBDRIVER}" | jq -r '.[2] // empty | strings' 2>/dev/null)"
    fi
    if [ -z "${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL}" ]; then
      DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY="need Selenium: 'ddev add-on get ddev/ddev-selenium-standalone-chrome && ddev restart'"
    elif ! curl -sf -o /dev/null --connect-timeout 2 --max-time 2 "${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL%/}/status"; then
      DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY="need a WebDriver; the one at ${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL} (MINK_DRIVER_ARGS_WEBDRIVER) isn't answering"
    fi
  fi
  [ -z "${DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY}" ]
}

# Return 0 when the WebDriver ddev_module_developer_webdriver found answering
# earlier in this process no longer answers <url>/status (within 2 seconds):
# the Selenium container was OOM-killed, or stopped, mid-run. The cached
# check is then reset, so the next ddev_module_developer_webdriver says it
# isn't answering.
#
# Usage: ddev_module_developer_webdriver_gone
ddev_module_developer_webdriver_gone() {
  [ -n "${DDEV_MODULE_DEVELOPER_WEBDRIVER_CHECKED:-}" ] && [ -z "${DDEV_MODULE_DEVELOPER_WEBDRIVER_WHY:-}" ] \
    && [ -n "${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL:-}" ] || return 1
  ! curl -sf -o /dev/null --connect-timeout 2 --max-time 2 "${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL%/}/status" || return 1
  DDEV_MODULE_DEVELOPER_WEBDRIVER_CHECKED=""
  return 0
}

# The hint for a WebDriver that stopped answering mid-run.
ddev_module_developer_webdriver_gone_hint() {
  printf '%s\n' "The WebDriver at ${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL} stopped answering during the run, so FunctionalJavascript tests that failed with 'tab crashed' or 'Could not open connection' most likely failed for that reason: the browser ran out of memory. See \"FunctionalJavascript tests crash or crawl\" in TROUBLESHOOTING.md (ddev-module-developer); 'ddev restart' starts the Selenium container again."
}

# Print the browser of the WebDriver ddev_module_developer_webdriver found,
# as "<name> <version>" (Chromium 155.0), from its <url>/status: a Selenium
# server's slots name the browser and version they offer (Chromium when the
# binary is chromium), and a plain ChromeDriver gives its own version, whose
# major is the browser's ("ChromeDriver 127.0.6533.88"). Nothing when there
# is no WebDriver or it doesn't say. No session is started.
#
# Usage: ddev_module_developer_webdriver_browser
ddev_module_developer_webdriver_browser() {
  ddev_module_developer_webdriver || return 0
  curl -sf --connect-timeout 2 --max-time 2 "${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL%/}/status" 2>/dev/null | jq -r '
    ([.value.nodes[]?.slots[]?.stereotype | select((.browserVersion // "") != "")] | first) as $s
    | if $s then
        (if (($s["goog:chromeOptions"].binary // "") | test("chromium"; "i")) then "Chromium"
         elif $s.browserName == "chrome" then "Chrome"
         elif $s.browserName == "MicrosoftEdge" then "Edge"
         else ($s.browserName | ascii_downcase | (.[:1] | ascii_upcase) + .[1:]) end)
        + " " + $s.browserVersion
      elif (.value.build.version // "") != "" and ((.value.message // "") | test("ChromeDriver"))
        then "ChromeDriver " + (.value.build.version | split(" ")[0])
      else empty end' 2>/dev/null | head -n 1
}

# Print the tests/src/<type> directories at or below <dir>, one a line
# (<type> defaults to FunctionalJavascript).
#
# Usage: ddev_module_developer_type_test_dirs <dir> [<type>]
ddev_module_developer_type_test_dirs() {
  find -L "$1" \( -name vendor -o -name node_modules -o -name .git \) -prune \
    -o -type d -path "*/tests/src/${2:-FunctionalJavascript}" -print -prune 2>/dev/null | sort
}

# Print the FunctionalJavascript test directories at or below <dir>, one a
# line.
#
# Usage: ddev_module_developer_js_test_dirs <dir>
ddev_module_developer_js_test_dirs() {
  ddev_module_developer_type_test_dirs "$1" FunctionalJavascript
}

# Print the number of test classes (*Test.php under a tests/src/ directory)
# at or below <dir>; with "js", only FunctionalJavascript ones; with "other",
# all but those. With <types> (the tests/src/<directory> names CI's --types
# keeps, space-separated; may be empty), only classes in those directories.
#
# Usage: ddev_module_developer_test_count <dir> [js|other|all] [<types>]
ddev_module_developer_test_count() {
  local files type keep=""
  files="$(find -L "$1" \( -name vendor -o -name node_modules -o -name .git \) -prune \
    -o -type f -name '*Test.php' -path '*/tests/src/*' -print 2>/dev/null)"
  if [ -n "${files}" ] && [ "$#" -ge 3 ]; then
    for type in $3; do keep+="${keep:+|}${type}"; done
    if [ -n "${keep}" ]; then
      files="$(printf '%s\n' "${files}" | grep -E "/tests/src/(${keep})/" || true)"
    else
      files=""
    fi
  fi
  [ -n "${files}" ] || { echo 0; return 0; }
  case "${2:-}" in
    js)    printf '%s\n' "${files}" | grep -c '/tests/src/FunctionalJavascript/' ;;
    other) printf '%s\n' "${files}" | grep -vc '/tests/src/FunctionalJavascript/' ;;
    *)     printf '%s\n' "${files}" | wc -l | tr -d ' ' ;;
  esac
  return 0
}

# Print "<count> FunctionalJavascript" for the test classes at or below <dir>
# a run against a build leaves out (FunctionalJavascript, when
# ddev_module_developer_webdriver fails), or nothing when there are none.
# With <types> (see ddev_module_developer_test_count), only when CI's --types
# keeps FunctionalJavascript: otherwise CI doesn't run them either.
#
# Usage: ddev_module_developer_tests_not_run <dir> [<types>]
ddev_module_developer_tests_not_run() {
  local count
  ! ddev_module_developer_webdriver || return 0
  if [ "$#" -ge 2 ]; then
    case " $2 " in
      *" FunctionalJavascript "*) ;;
      *) return 0 ;;
    esac
  fi
  count="$(ddev_module_developer_test_count "$1" js)"
  [ "${count:-0}" -eq 0 ] || printf '%s FunctionalJavascript\n' "${count}"
}

# Print the Drupal version of the codebase whose docroot is <web dir>
# (\Drupal::VERSION, read from core/lib/Drupal.php), or nothing.
#
# Usage: ddev_module_developer_core_version <web dir>
ddev_module_developer_core_version() {
  sed -nE "s/^ *const VERSION = '([^']+)';.*/\1/p" "$1/core/lib/Drupal.php" 2>/dev/null | head -n 1
}

# Explain that the module-developer volume isn't writable, and how to fix it.
# A named volume takes its owner from the image directory it is first
# mounted on, so a volume created before the image made that directory the
# web user's (an add-on update that didn't replace the old Dockerfile, for
# one) stays root's until it is recreated.
#
# Usage: ddev_module_developer_volume_not_writable >&2
ddev_module_developer_volume_not_writable() {
  local volume="${DDEV_SITENAME:-<project>}-module-developer"
  printf '%s
' \
    "The module-developer volume at ${DDEV_MODULE_DEVELOPER_DATA_DIR} isn't writable by the web user ($(stat -c '%U:%G %a' "${DDEV_MODULE_DEVELOPER_DATA_DIR}" 2>/dev/null))." \
    "It was probably created before the add-on's image step that makes it so. Recreate it" \
    "(this removes the variant builds and the upstream cache in it), on the host:" \
    "  ddev stop && docker volume rm ${volume} && ddev start" \
    "If it comes back the same, see 'The module-developer volume isn't writable' in TROUBLESHOOTING.md."
}

# Normalize the caller's positional arguments in place. Sourced with no arguments,
# so "$@" is the command's own argument list.
ddev_module_developer_normalize_host_paths "$@"
set -- "${DDEV_MODULE_DEVELOPER_NORMALIZED_ARGS[@]}"
unset DDEV_MODULE_DEVELOPER_NORMALIZED_ARGS
