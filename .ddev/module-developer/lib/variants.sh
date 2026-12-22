#!/usr/bin/env bash
#ddev-generated
# shellcheck disable=SC2034  # MDV_* state is read by the commands that source this file.

# Build Drupal GitLab CI variant codebases in the module-developer volume, the
# way the templates' `composer` jobs build them, and report on them.
#
# Sourced by commands after init.sh and ci-versions.sh, and after
# ddev_module_developer_ci_versions_load:
#
#   # shellcheck source=../../module-developer/lib/variants.sh
#   source "${DDEV_MODULE_DEVELOPER_DIR}/lib/variants.sh"
#
# Layout of the volume (DDEV_MODULE_DEVELOPER_DATA_DIR):
#
#   cache/upstream/<repo>@<ref>/        upstream files (ci-versions.sh)
#   <module>/<variant>/                 one build: CI's $CI_PROJECT_DIR
#   <module>/<variant>/.module-developer/
#       stamp.json                      inputs, status, installed core
#       build.log                       output of the last build
#       composer-home/                  the build's own COMPOSER_HOME
#   <module>/.<variant>.lock            held while building
#
# `clean <variant>` and `clean --all` touch only the current module's
# builds; `clean --everywhere` every module's; `--everything` the whole
# volume.
#
# <module> is the PROJECT_NAME CI derives. A module named "cache" is safe:
# its builds are cache/<variant>/, beside cache/upstream/.
#
# What a build does mirrors `.composer-base` in includes/include.drupalci.main.yml
# at the default-ref tag 1.17.7, commit 293f46e0
# (December 2026), with these local differences:
#   - The module's files aren't copied into the build root. Each top-level
#     entry is a relative symlink back to the live source, except the paths
#     Composer writes to there (_MDV_ROOT_COPIES), which are copied, and
#     vendor/, which is never brought over. So composer.json's autoload,
#     patch and path-repository paths resolve as they do in CI, and Composer
#     never writes into the developer's source.
#   - symlink_project.php runs from the live module directory (it links from
#     its working directory), then its absolute links are made relative.
#   - Composer gets its own COMPOSER_HOME per build, so CI's
#     `composer global require mglaman/composer-drupal-lenient` neither needs
#     a writable global home nor affects the site's Composer.
#   - `composer install` runs with --prefer-dist, then the drupal/core commit
#     in composer.lock is shallow-fetched and added with
#     `rsync --ignore-existing` (patched files are kept; the test files dist
#     packages leave out are added).

: "${DDEV_MODULE_DEVELOPER_DATA_DIR:=/var/lib/module-developer}"

# Top-level module entries that are copied into the build root instead of
# linked, because Composer writes to them there: composer.json (expanded) and
# composer.lock, the core scaffold's [project-root] files, and the
# installer-paths roots outside the web root that expand_composer_json.php
# sets up (recipes/{$name}, drush/{$name}).
_MDV_ROOT_COPIES=(composer.lock .editorconfig .gitattributes recipes drush)

# Entries symlink_project.php never links (upstream's own list), plus vendor/.
_MDV_ROOT_SKIP=(.git .idea build.env get-file-via-curl.sh vendor)

# ---------------------------------------------------------------------------
# The module
# ---------------------------------------------------------------------------

# The module root for a path (see ddev_module_developer_module_root in
# init.sh). Returns 1 when there is none.
#
# Usage: ddev_module_developer_variants_module_root [<path>]
ddev_module_developer_variants_module_root() {
  ddev_module_developer_module_root "$@"
}

# Set MDV_PROJECT_NAME, MDV_PROJECT_TYPE, MDV_WEB_ROOT and MDV_PROJECT_FOLDER
# (relative to the build root) for a module root, as
# `.create-environment-variables` does: PROJECT_NAME / PROJECT_TYPE from the
# CI variables, else recipe.yml, else the only top-level *.info.yml, else the
# shortest *.info.yml name; the type from that info file; the directory name
# (less a fork's "-<number>") as CI_PROJECT_NAME.
#
# Usage: ddev_module_developer_variants_project <module root>
ddev_module_developer_variants_project() {
  local root="$1" name type web info base projects recipes
  local -a files
  name="$(ddev_module_developer_ci_versions_var "" PROJECT_NAME)"
  type="$(ddev_module_developer_ci_versions_var "" PROJECT_TYPE)"
  web="$(ddev_module_developer_ci_versions_var "" _WEB_ROOT)"
  [ -n "${web}" ] || web="web"

  if [ -z "${type}" ] && [ -f "${root}/recipe.yml" ]; then
    type="recipe"
  elif [ -z "${name}" ] && [ "${type}" != "recipe" ]; then
    mapfile -t files < <(cd "${root}" && compgen -G '*.info.yml')
    if [ "${#files[@]}" -eq 1 ]; then
      name="${files[0]%%.*}"
    else
      name="$(cd "${root}" && find . -name '*.info.yml' -not -path './vendor/*' -not -path "./${web}/*" 2>/dev/null \
        | rev | cut -d/ -f1 | rev | awk '{print length($0)"."$0}' | sort -g -k1,1 | head -1 | cut -d. -f2)"
    fi
  fi
  if [ -z "${name}" ]; then
    base="${root##*/}"
    [[ "${base}" =~ ^(.+)-[0-9]+$ ]] && base="${BASH_REMATCH[1]}"
    name="${base}"
  elif [ -z "${type}" ]; then
    info="$(cd "${root}" && find . -name "${name}.info.yml" 2>/dev/null | head -1)"
    if [ -n "${info}" ]; then
      type="$(sed -n -e 's/^[[:space:]]*type[[:space:]]*:[[:space:]]*//ip' "${root}/${info}" | head -1 \
        | tr '[:upper:]' '[:lower:]' | tr -d "'\"\r\n" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    fi
  fi
  [ -n "${type}" ] || type="module"

  if [ "${type}" = "recipe" ]; then
    recipes="$(ddev_module_developer_ci_versions_var "" DRUPAL_RECIPES_PATH)"
    MDV_PROJECT_FOLDER="${recipes:-recipes}/${name}"
  else
    projects="$(ddev_module_developer_ci_versions_var "" DRUPAL_PROJECTS_PATH)"
    MDV_PROJECT_FOLDER="${web}/${projects:-${type}s/custom}/${name}"
  fi
  MDV_PROJECT_NAME="${name}"
  MDV_PROJECT_TYPE="${type}"
  MDV_WEB_ROOT="${web}"
}

# Print the build directory for a variant of the module last passed to
# ddev_module_developer_variants_project.
ddev_module_developer_variant_dir() {
  printf '%s/%s/%s' "${DDEV_MODULE_DEVELOPER_DATA_DIR}" "${MDV_PROJECT_NAME}" "$1"
}

# Print <package>'s version in a Composer installed.json (Composer 2's
# object or Composer 1's array), without a leading "v", or nothing.
#
# Usage: _mdv_package_version <installed.json> <package>
_mdv_package_version() {
  [ -f "$1" ] || return 0
  jq -r --arg n "$2" \
    '[(if type == "array" then . else .packages end)[]? | select(.name == $n) | .version] | first // empty | sub("^v"; "")' \
    "$1" 2>/dev/null
}

# Print "PHP_CodeSniffer <v> and Coder <v>" for an installed.json ("?" for a
# version that isn't there).
_mdv_phpcs_versions() {
  local phpcs coder
  phpcs="$(_mdv_package_version "$1" squizlabs/php_codesniffer)"
  coder="$(_mdv_package_version "$1" drupal/coder)"
  printf 'PHP_CodeSniffer %s and Coder %s' "${phpcs:-?}" "${coder:-?}"
}

# The environment line for `ddev phpcs` on the site (see "Environment
# warnings" under checks in AGENTS.md): the PHP_CodeSniffer and Coder
# versions it uses (the site's vendor/, as the command prefers it, else the
# image's global install) against the current build's, which are CI's phpcs
# job's (it `needs: [composer]`). Nothing when they match; a "-" line when
# there is no built current build. After ddev_module_developer_variants_project
# for the module root.
#
# Usage: ddev_module_developer_phpcs_versions_line
ddev_module_developer_phpcs_versions_line() {
  local json where here build status there
  if [ -x "${DDEV_APPROOT}/vendor/bin/phpcs" ]; then
    json="${DDEV_APPROOT}/vendor/composer/installed.json"
    where="the site's"
  else
    json="${DDEV_MODULE_DEVELOPER_GLOBAL_COMPOSER:-/usr/local/composer}/vendor/composer/installed.json"
    where="the image's"
  fi
  here="$(_mdv_phpcs_versions "${json}")"
  build="$(ddev_module_developer_variant_dir current)"
  status="$(jq -r '.status // ""' "${build}/.module-developer/stamp.json" 2>/dev/null)"
  if [ "${status}" != "built" ] || [ ! -f "${build}/vendor/composer/installed.json" ]; then
    case "${status}" in
      "") status="no current build; 'ddev variants build current' makes one" ;;
      built) status="the current build has no vendor/composer/installed.json" ;;
      failed) status="the current build failed; 'ddev variants build current' remakes it" ;;
      *) status="the current build is being built" ;;
    esac
    echo "  -  ${here} (${where}) not compared with CI  (${status})"
    return 0
  fi
  there="$(_mdv_phpcs_versions "${build}/vendor/composer/installed.json")"
  [ "${here}" != "${there}" ] || return 0
  echo "  ⚠  ${here} here (${where}); CI's current build has ${there} (--fresh-current uses them)"
}

# Every build name: the composer variants, then the Drupal CMS job's build.
DDEV_MODULE_DEVELOPER_BUILDS=("${DDEV_MODULE_DEVELOPER_VARIANTS[@]}" drupal-cms)

# Return 0 when <name> is a build name (a variant, or drupal-cms).
ddev_module_developer_is_variant() {
  local v
  for v in "${DDEV_MODULE_DEVELOPER_BUILDS[@]}"; do
    [ "${v}" = "$1" ] && return 0
  done
  return 1
}

# Set MDV_ROW_OPTED / _CORE / _PHP / _STABILITY / _REASON for <variant> from
# ddev_module_developer_ci_versions_rows.
_mdv_row() {
  local name job opted core php stability reason
  if [ "$1" = "drupal-cms" ]; then
    # Also MDV_ROW_TEMPLATE / _TEMPLATE_VERSION.
    IFS=$'\t' read -r name job MDV_ROW_OPTED MDV_ROW_TEMPLATE MDV_ROW_TEMPLATE_VERSION MDV_ROW_PHP MDV_ROW_REASON \
      < <(ddev_module_developer_ci_versions_dcms_row)
    MDV_ROW_CORE="-"
    MDV_ROW_STABILITY="-"
    return 0
  fi
  while IFS=$'\t' read -r name job opted core php stability reason; do
    if [ "${name}" = "$1" ]; then
      MDV_ROW_OPTED="${opted}"
      MDV_ROW_CORE="${core}"
      MDV_ROW_PHP="${php}"
      MDV_ROW_STABILITY="${stability}"
      MDV_ROW_REASON="${reason}"
      return 0
    fi
  done < <(ddev_module_developer_ci_versions_rows)
  return 1
}

# Print a path relative to a directory, without resolving symlinks.
_mdv_relpath() {
  realpath -s -m --relative-to="$2" "$1"
}

_mdv_sha() {
  if [ -f "$1" ]; then sha256sum "$1" | cut -d' ' -f1; else printf 'none'; fi
}

# _LENIENT_ALLOW_LIST / _COMPOSER_PATCHES_FILE for <variant>, falling back to
# the deprecated names as `.create-environment-variables` does.
_mdv_lenient() {
  local v
  v="$(ddev_module_developer_ci_versions_var "$1" _LENIENT_ALLOW_LIST)"
  [ -n "${v}" ] || v="$(ddev_module_developer_ci_versions_var "$1" LENIENT_ALLOW_LIST)"
  printf '%s' "${v}"
}
_mdv_patches_file() {
  local v
  v="$(ddev_module_developer_ci_versions_var "$1" _COMPOSER_PATCHES_FILE)"
  [ -n "${v}" ] || v="$(ddev_module_developer_ci_versions_var "$1" COMPOSER_PATCHES_FILE)"
  printf '%s' "${v}"
}

# Print the hash input for the patches file as expand_composer_json.php finds
# it: <file>, else .gitlab-ci/<file>, else a URL as given.
_mdv_patches_input() {
  local root="$1" file="$2"
  if [ -z "${file}" ]; then printf ''
  elif [ -f "${root}/${file}" ]; then _mdv_sha "${root}/${file}"
  elif [ -f "${root}/.gitlab-ci/${file}" ]; then _mdv_sha "${root}/.gitlab-ci/${file}"
  else printf 'url-or-missing:%s' "${file}"
  fi
}

# ---------------------------------------------------------------------------
# Inputs and status
# ---------------------------------------------------------------------------

# Print the COMPOSER_* variables <variant>'s composer job passes to Composer
# (see _mdv_composer_env), sorted, without COMPOSER_HOME and COMPOSER_AUTH,
# which are local, not CI's.
_mdv_composer_vars() {
  _mdv_composer_env "$1" /x | grep -v -e '^COMPOSER_HOME=' -e '^COMPOSER_AUTH=' | sort
}

# Print the build inputs for <variant> of the module at <root> as a JSON
# object. A build whose stamp has different inputs is stale. The script
# hashes come from DDEV_MODULE_DEVELOPER_SCRIPTS_DIR (blank when unknown, and
# then not compared). `templates` (repo@ref, as written) is recorded but not
# compared: every value the build takes from the templates is an input of its
# own, and two names for the same commit (`default-ref` and a pinned sha)
# would otherwise read as stale.
#
# Usage: _mdv_inputs <root> <variant>
_mdv_inputs() {
  local root="$1" variant="$2" scripts="${DDEV_MODULE_DEVELOPER_SCRIPTS_DIR:-}" expand="" symlink=""
  if [ "${variant}" = "drupal-cms" ]; then
    _mdv_dcms_inputs "${root}"
    return
  fi
  if [ -n "${scripts}" ]; then
    expand="$(_mdv_sha "${scripts}/expand_composer_json.php")"
    symlink="$(_mdv_sha "${scripts}/symlink_project.php")"
  fi
  jq -n -c \
    --arg source "${root#"${DDEV_APPROOT}"/}" \
    --arg composer_json "$(_mdv_sha "${root}/composer.json")" \
    --arg composer_lock "$(_mdv_sha "${root}/composer.lock")" \
    --arg patches "$(_mdv_patches_input "${root}" "$(_mdv_patches_file "${variant}")")" \
    --arg core "$(ddev_module_developer_ci_versions_var "${variant}" DRUPAL_CORE)" \
    --arg php "$(ddev_module_developer_ci_versions_var "${variant}" PHP_VERSION)" \
    --arg stability "$(ddev_module_developer_ci_versions_var "${variant}" MINIMUM_STABILITY_OVERRIDE)" \
    --arg lenient "$(_mdv_lenient "${variant}")" \
    --arg composer_extra "$(ddev_module_developer_ci_versions_var "${variant}" COMPOSER_EXTRA)" \
    --arg web_root "${MDV_WEB_ROOT}" \
    --arg project_folder "${MDV_PROJECT_FOLDER}" \
    --arg ignore_core "$(ddev_module_developer_ci_versions_var "${variant}" IGNORE_PROJECT_DRUPAL_CORE_VERSION)" \
    --arg composer_symlink "$(ddev_module_developer_ci_versions_var "${variant}" _COMPOSER_SYMLINK)" \
    --arg composer_vars "$(_mdv_composer_vars "${variant}" | sha256sum | cut -d' ' -f1)" \
    --arg templates "${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}@${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}" \
    --arg expand_script "${expand}" \
    --arg symlink_script "${symlink}" \
    '$ARGS.named'
}

# Print why a build with <old> inputs is stale against <new> inputs, as a
# "; "-separated list, or nothing when it isn't.
_mdv_stale_reasons() {
  local old="$1" new="$2"
  jq -n -r --argjson old "${old}" --argjson new "${new}" '
    def show: if . == "" or . == null then "-" else . end;
    [
      (if $old.source != $new.source then "built from " + ($old.source | show) else empty end),
      (if $old.composer_json != $new.composer_json then "composer.json changed" else empty end),
      (if $old.composer_lock != $new.composer_lock then "composer.lock changed" else empty end),
      (if $old.patches != $new.patches then "patches file changed" else empty end),
      (if $old.core != $new.core then "core " + ($old.core | show) + " → " + ($new.core | show) else empty end),
      (if $old.php != $new.php then "PHP " + ($old.php | show) + " → " + ($new.php | show) else empty end),
      (if $old.stability != $new.stability then "stability " + ($old.stability | show) + " → " + ($new.stability | show) else empty end),
      (if $old.lenient != $new.lenient then "_LENIENT_ALLOW_LIST changed" else empty end),
      (if $old.composer_extra != $new.composer_extra then "COMPOSER_EXTRA changed" else empty end),
      (if $old.web_root != $new.web_root or $old.project_folder != $new.project_folder then "project folder changed" else empty end),
      (if $old.ignore_core != $new.ignore_core then "IGNORE_PROJECT_DRUPAL_CORE_VERSION " + ($old.ignore_core | show) + " → " + ($new.ignore_core | show) else empty end),
      (if $old.composer_symlink != $new.composer_symlink then "_COMPOSER_SYMLINK " + ($old.composer_symlink | show) + " → " + ($new.composer_symlink | show) else empty end),
      (if $old.composer_vars != $new.composer_vars then "COMPOSER_* variables changed" else empty end),
      (if $new.expand_script != "" and $old.expand_script != $new.expand_script then "expand_composer_json.php changed upstream" else empty end),
      (if $new.symlink_script != "" and $old.symlink_script != $new.symlink_script then "symlink_project.php changed upstream" else empty end)
    ] | join("; ")'
}

# Print why the build whose stamp is <stamp> is too old, or nothing. Only a
# build of a -dev core goes stale with age: its branch moves, while a build
# pinned to a release changes only when its inputs do. A build is -dev when
# its core constraint (inputs.core) or the core it installed is one
# (`11.5.x-dev`, `dev-main`, `^11@dev`). The limit is
# MODULE_DEVELOPER_DEV_BUILD_MAX_AGE days (default 7; 0 turns it off; any
# value that isn't a whole number counts as the default).
#
# A drupal-cms build always ages the same way: CI's Drupal CMS job installs
# the latest drupal/recommended-project and site template every time.
_mdv_dev_age_reason() {
  local stamp="$1" max="${MODULE_DEVELOPER_DEV_BUILD_MAX_AGE:-7}"
  [[ "${max}" =~ ^[0-9]+$ ]] || max=7
  max=$((10#${max}))
  [ "${max}" -gt 0 ] || return 0
  jq -r --argjson now "$(date +%s)" --argjson max "${max}" '
    if (.built_at | type) != "number" or ($now - .built_at) <= ($max * 86400) then empty
    elif .variant == "drupal-cms"
    then "build is \((($now - .built_at) / 86400) | floor) days old (limit \($max), MODULE_DEVELOPER_DEV_BUILD_MAX_AGE; CI installs the latest releases)"
    elif (((.inputs.core // "") + " " + (.installed_core // "")) | test("-dev|dev-|@dev"))
    then "-dev build is \((($now - .built_at) / 86400) | floor) days old (limit \($max), MODULE_DEVELOPER_DEV_BUILD_MAX_AGE)"
    else empty end' "${stamp}" 2>/dev/null
}

# Set the status of <variant>'s build of the module at <root> (after
# ddev_module_developer_variants_project):
#   MDV_STATUS       not-built | fresh | stale | failed | building
#   MDV_REASON       why stale / failed
#   MDV_INSTALLED    installed drupal/core version, or blank
#   MDV_TIME         epoch of the build (or of the failed attempt), or blank
#   MDV_FAILED_STEP  the step a failed build stopped at ("preflight" when it
#                    couldn't start, "interrupted"), or blank
#
# <dir> defaults to the variant's build directory for the current module.
#
# Usage: ddev_module_developer_variant_status <root> <variant> [<dir>]
ddev_module_developer_variant_status() {
  local root="$1" variant="$2" dir="${3:-}" stamp status inputs lock age
  [ -n "${dir}" ] || dir="$(ddev_module_developer_variant_dir "${variant}")"
  stamp="${dir}/.module-developer/stamp.json"
  MDV_STATUS="not-built"
  MDV_REASON=""
  MDV_INSTALLED=""
  MDV_TIME=""
  MDV_FAILED_STEP=""
  [ -f "${stamp}" ] || return 0

  status="$(jq -r '.status // ""' "${stamp}" 2>/dev/null)"
  MDV_INSTALLED="$(jq -r '.installed_core // ""' "${stamp}" 2>/dev/null)"
  MDV_TIME="$(jq -r '.built_at // .started_at // ""' "${stamp}" 2>/dev/null)"
  case "${status}" in
    built)
      inputs="$(jq -c '.inputs' "${stamp}" 2>/dev/null)"
      if [ "${variant}" = "drupal-cms" ]; then
        MDV_REASON="$(_mdv_dcms_stale_reasons "${inputs}" "$(_mdv_inputs "${root}" "${variant}")" 2>/dev/null)"
      else
        MDV_REASON="$(_mdv_stale_reasons "${inputs}" "$(_mdv_inputs "${root}" "${variant}")" 2>/dev/null)"
      fi
      age="$(_mdv_dev_age_reason "${stamp}")"
      [ -z "${age}" ] || MDV_REASON="${MDV_REASON:+${MDV_REASON}; }${age}"
      if [ -n "${MDV_REASON}" ]; then MDV_STATUS="stale"; else MDV_STATUS="fresh"; fi
      ;;
    building)
      lock="${dir%/*}/.${variant}.lock"
      if [ -f "${lock}" ] && ! flock -n "${lock}" true 2>/dev/null; then
        MDV_STATUS="building"
      else
        MDV_STATUS="failed"
        MDV_REASON="interrupted"
        MDV_FAILED_STEP="interrupted"
      fi
      ;;
    *)
      MDV_STATUS="failed"
      MDV_REASON="$(jq -r '.error // ""' "${stamp}" 2>/dev/null)"
      MDV_FAILED_STEP="$(jq -r '.failed_step // ""' "${stamp}" 2>/dev/null)"
      ;;
  esac
}

# Write <dir>/.module-developer/stamp.json. <fields> is a JSON object merged
# over the common fields.
_mdv_write_stamp() {
  local dir="$1" status="$2" fields="${3:-}" hash
  [ -n "${fields}" ] || fields='{}'
  hash="$(printf '%s' "${MDV_INPUTS}" | sha256sum | cut -d' ' -f1)"
  mkdir -p "${dir}/.module-developer" 2>/dev/null || return 1
  jq -n \
    --arg status "${status}" \
    --arg variant "${MDV_VARIANT}" \
    --arg module "${MDV_PROJECT_NAME}" \
    --arg project_type "${MDV_PROJECT_TYPE}" \
    --argjson inputs "${MDV_INPUTS}" \
    --arg started_at "${MDV_STARTED_AT}" \
    --arg input_hash "${hash}" \
    --argjson fields "${fields}" \
    '{format: 1, status: $status, variant: $variant, module: $module, project_type: $project_type,
      inputs: $inputs, input_hash: $input_hash, started_at: ($started_at | tonumber)} + $fields' \
    > "${dir}/.module-developer/stamp.json.tmp" \
    && mv "${dir}/.module-developer/stamp.json.tmp" "${dir}/.module-developer/stamp.json"
}

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

# Composer, the PHP binary and the environment the build's commands run with.
_mdv_composer() {
  (cd "${MDV_DIR}" && env -u COMPOSER "${MDV_ENV[@]}" "${MDV_PHP_BIN}" "${MDV_COMPOSER}" "$@")
}

# Print and record the current build step.
_mdv_step() {
  printf '%s' "$1" > "${MDV_META}/step"
  printf '\n==> %s\n' "$1"
}

_mdv_fail() {
  printf '\nERROR: %s\n' "$1" >&2
  printf '%s' "$1" > "${MDV_META}/error"
  exit 1
}

# Print the environment Composer gets: every COMPOSER_* CI variable as the
# variant's job sees it (COMPOSER_NO_INTERACTION, COMPOSER_NO_BLOCKING, …),
# its own COMPOSER_HOME, and COMPOSER_AUTH from the container's auth.json
# when it isn't set already. One NAME=value per line (NUL-free values).
_mdv_composer_env() {
  local variant="$1" home="$2" name auth=""
  while IFS= read -r name; do
    case "${name}" in
      COMPOSER_HOME | COMPOSER_CACHE_DIR | COMPOSER_EXTRA | COMPOSER_PLUGIN_CONSTRAINT) continue ;;
      COMPOSER_*) printf '%s=%s\n' "${name}" "$(ddev_module_developer_ci_versions_var "${variant}" "${name}")" ;;
    esac
  done < <(ddev_module_developer_ci_versions_names "${variant}" | sort -u)
  printf 'COMPOSER_HOME=%s\n' "${home}"
  if [ -z "${COMPOSER_AUTH:-}" ]; then
    for name in "${COMPOSER_HOME:-}/auth.json" "${HOME}/.composer/auth.json" "${HOME}/.config/composer/auth.json"; do
      if [ -f "${name}" ]; then auth="$(jq -c . "${name}" 2>/dev/null)"; break; fi
    done
    [ -z "${auth}" ] || printf 'COMPOSER_AUTH=%s\n' "${auth}"
  fi
}

# Print the module's top-level entries CI's clone would have (`ls -A` there):
# when the module root is its own git repository's top level, gitignored
# entries are left out; otherwise all of them.
_mdv_project_files() {
  local root="$1" top
  top="$(git -C "${root}" rev-parse --show-toplevel 2>/dev/null)"
  if [ -n "${top}" ] && [ "${top}" = "$(cd "${root}" && pwd -P)" ]; then
    (cd "${root}" && ls -A | grep -vxF -f <(ls -A | git check-ignore --stdin 2>/dev/null; echo '/') )
  else
    (cd "${root}" && ls -A)
  fi
}

# The build steps, run in a subshell with output to the build log. Exits
# non-zero at the first failure, having written the reason to
# ${MDV_META}/error. Writes installed_core, core_ref and drush to
# ${MDV_META}/result.
_mdv_build_steps() {
  local root="$1" variant="$2" e pfiles lenient patches extra_raw verbose="" core_rel
  local lock cver curl_ cref inst tmpd fetched installed copy_option="" target
  local -a extra=()
  set -o pipefail

  _mdv_step "Bringing the module's top-level files into the build root"
  pfiles="$(_mdv_project_files "${root}")"
  while IFS= read -r e; do
    [ -n "${e}" ] || continue
    if [ "${e}" = "${MDV_WEB_ROOT}" ] && [ -d "${root}/${e}" ]; then
      _mdv_fail "This project contains a top-level directory named '${MDV_WEB_ROOT}' which is the same as the variable _WEB_ROOT. This variable defines the location for installing Drupal core and the clash may cause some jobs to fail or give misleading results. To resolve this, you can either rename the directory within your project or set a different custom value for the _WEB_ROOT variable."
    fi
    case " ${_MDV_ROOT_SKIP[*]} composer.json " in *" ${e} "*) continue ;; esac
    case " ${_MDV_ROOT_COPIES[*]} " in
      *" ${e} "*) cp -a "${root}/${e}" "${MDV_DIR}/${e}" || _mdv_fail "could not copy ${e}" ;;
      *) ln -s "$(_mdv_relpath "${root}/${e}" "${MDV_DIR}")" "${MDV_DIR}/${e}" || _mdv_fail "could not link ${e}" ;;
    esac
  done <<< "${pfiles}"
  if [ -f "${root}/composer.json" ]; then
    cp "${root}/composer.json" "${MDV_DIR}/composer.json" || _mdv_fail "could not copy composer.json"
    echo "composer.json copied from the module"
  else
    echo "{}" > "${MDV_DIR}/composer.json"
    echo "Project has no composer.json so creating an empty one"
  fi

  [ "$(ddev_module_developer_ci_versions_var "${variant}" SCRIPT_VERBOSE)" = "1" ] && verbose="--verbose"
  lenient="$(_mdv_lenient "${variant}")"
  patches="$(_mdv_patches_file "${variant}")"

  if [ -n "${lenient}" ]; then
    _mdv_step "Installing the Lenient plugin (_LENIENT_ALLOW_LIST is set)"
    _mdv_composer global config --no-plugins allow-plugins.mglaman/composer-drupal-lenient true \
      || _mdv_fail "composer global config for the Lenient plugin failed"
    _mdv_composer global require mglaman/composer-drupal-lenient \
      || _mdv_fail "composer global require mglaman/composer-drupal-lenient failed"
  fi

  _mdv_step "expand_composer_json.php"
  cp "${DDEV_MODULE_DEVELOPER_SCRIPTS_DIR}/expand_composer_json.php" "${MDV_DIR}/" \
    || _mdv_fail "could not copy expand_composer_json.php"
  # shellcheck disable=SC2086  # $verbose is empty or one flag, as in CI.
  (cd "${MDV_DIR}" && env -u COMPOSER "${MDV_ENV[@]}" \
    PROJECT_NAME="${MDV_PROJECT_NAME}" \
    DRUPAL_CORE="$(ddev_module_developer_ci_versions_var "${variant}" DRUPAL_CORE)" \
    IGNORE_PROJECT_DRUPAL_CORE_VERSION="$(ddev_module_developer_ci_versions_var "${variant}" IGNORE_PROJECT_DRUPAL_CORE_VERSION)" \
    MINIMUM_STABILITY_OVERRIDE="$(ddev_module_developer_ci_versions_var "${variant}" MINIMUM_STABILITY_OVERRIDE)" \
    _LENIENT_ALLOW_LIST="${lenient}" \
    _COMPOSER_PATCHES_FILE="${patches}" \
    _WEB_ROOT="${MDV_WEB_ROOT}" \
    "${MDV_PHP_BIN}" expand_composer_json.php ${verbose}) \
    || _mdv_fail "expand_composer_json.php failed, check the log above"
  rm -f "${MDV_DIR}/expand_composer_json.php"

  extra_raw="$(ddev_module_developer_ci_versions_var "${variant}" COMPOSER_EXTRA)"
  read -r -a extra <<< "${extra_raw}"
  _mdv_step "composer install --prefer-dist${extra_raw:+ ${extra_raw}}"
  _mdv_composer install --prefer-dist "${extra[@]}" || _mdv_fail "composer install failed"

  _mdv_step "Requiring drush (if not present)"
  if _mdv_composer show -- drush/drush >/dev/null 2>&1; then
    echo "Drush is already installed"
    echo "drush=present" >> "${MDV_META}/result"
  else
    cp "${MDV_DIR}/composer.json" "${MDV_META}/tmp/composer.json.backup-require-drush"
    cp "${MDV_DIR}/composer.lock" "${MDV_META}/tmp/composer.lock.backup-require-drush" 2>/dev/null
    if _mdv_composer require --dev --update-with-all-dependencies --prefer-dist drush/drush; then
      echo "drush=installed" >> "${MDV_META}/result"
    else
      echo "WARNING: Drush could NOT be installed. This is not a hard dependency for the default jobs, so this is just a warning."
      echo "drush=failed" >> "${MDV_META}/result"
      cp "${MDV_META}/tmp/composer.json.backup-require-drush" "${MDV_DIR}/composer.json"
      cp "${MDV_META}/tmp/composer.lock.backup-require-drush" "${MDV_DIR}/composer.lock" 2>/dev/null
      _mdv_composer install --prefer-dist "${extra[@]}" || _mdv_fail "composer install (after reverting drush) failed"
    fi
  fi

  _mdv_step "Adding drupal/core's test files from source"
  core_rel="${MDV_WEB_ROOT}/core"
  lock="${MDV_DIR}/composer.lock"
  [ -d "${MDV_DIR}/${core_rel}" ] || _mdv_fail "${core_rel} doesn't exist after composer install"
  IFS=$'\t' read -r cver curl_ cref < <(jq -r '(.packages + (.["packages-dev"] // []))[]
    | select(.name == "drupal/core") | [.version, (.source.url // ""), (.source.reference // "")] | @tsv' "${lock}" 2>/dev/null)
  inst="$(jq -r '(.packages? // .)[]? | select(.name? == "drupal/core") | .["installation-source"] // empty' \
    "${MDV_DIR}/vendor/composer/installed.json" 2>/dev/null)"
  if [ "${inst}" = "source" ]; then
    echo "drupal/core was installed from source; nothing to add"
  else
    [ -n "${cref}" ] && [ -n "${curl_}" ] || _mdv_fail "composer.lock has no source reference for drupal/core"
    tmpd="${MDV_META}/tmp/core-source"
    rm -rf "${tmpd}"
    git init -q "${tmpd}" && git -C "${tmpd}" remote add origin "${curl_}" \
      || _mdv_fail "git init failed"
    echo "git fetch --depth 1 origin ${cref}  (${curl_}, drupal/core ${cver})"
    fetched=""
    if git -C "${tmpd}" fetch -q --depth 1 origin "${cref}"; then
      fetched="${cref}"
    elif [[ "${cver}" != *dev* ]]; then
      echo "Fetching the commit failed; trying the tag ${cver}"
      git -C "${tmpd}" fetch -q --depth 1 origin "refs/tags/${cver}" && fetched="refs/tags/${cver}"
    fi
    [ -n "${fetched}" ] || _mdv_fail "could not fetch drupal/core ${cref} from ${curl_}"
    git -C "${tmpd}" -c advice.detachedHead=false checkout -q FETCH_HEAD \
      || _mdv_fail "git checkout of drupal/core ${fetched} failed"
    rsync -a --ignore-existing --exclude=/.git "${tmpd}/" "${MDV_DIR}/${core_rel}/" \
      || _mdv_fail "rsync of drupal/core's source into ${core_rel} failed"
    rm -rf "${tmpd}"
    echo "Added the files missing from ${core_rel} (existing and patched files kept)"
  fi
  echo "core_ref=${cref}" >> "${MDV_META}/result"

  installed="$("${MDV_PHP_BIN}" -r 'include $argv[1]; echo \Drupal::VERSION;' "${MDV_DIR}/vendor/autoload.php" 2>/dev/null | tail -n 1)"
  echo "INSTALLED_DRUPAL_VERSION=${installed}"
  echo "installed_core=${installed}" >> "${MDV_META}/result"

  _mdv_step "symlink_project.php (into ${MDV_PROJECT_FOLDER})"
  [ "$(ddev_module_developer_ci_versions_var "${variant}" _COMPOSER_SYMLINK)" = "0" ] && copy_option="--copy"
  cp "${DDEV_MODULE_DEVELOPER_SCRIPTS_DIR}/symlink_project.php" "${MDV_DIR}/" \
    || _mdv_fail "could not copy symlink_project.php"
  # It links (or copies) from its working directory, so run it from the live
  # module, with the build's vendor/autoload.php beside the script.
  # shellcheck disable=SC2086
  (cd "${root}" && env -u COMPOSER "${MDV_ENV[@]}" \
    DRUPAL_PROJECT_FOLDER="${MDV_DIR}/${MDV_PROJECT_FOLDER}" \
    PROJECT_FILES="${pfiles}" \
    _WEB_ROOT="${MDV_WEB_ROOT}" \
    "${MDV_PHP_BIN}" "${MDV_DIR}/symlink_project.php" ${verbose} ${copy_option}) \
    || _mdv_fail "Error during symlink process, check the log above"
  rm -f "${MDV_DIR}/symlink_project.php"
  while IFS= read -r -d '' e; do
    target="$(readlink "${e}")"
    case "${target}" in
      /*) ln -sfn "$(_mdv_relpath "${target}" "${e%/*}")" "${e}" || _mdv_fail "could not make ${e} relative" ;;
    esac
  done < <(find "${MDV_DIR}/${MDV_PROJECT_FOLDER}" -mindepth 1 -maxdepth 1 -type l -print0)
  echo "Files and folders in ${MDV_PROJECT_FOLDER}:"
  ls -la "${MDV_DIR}/${MDV_PROJECT_FOLDER}" | tail -n +2

  touch "${MDV_DIR}/${core_rel}/.env"
}

# Remove a build directory. Drupal's installer leaves a drupal-cms build's
# web/sites/default read-only, so everything is made writable first.
_mdv_rm_build() {
  [ -e "$1" ] || return 0
  chmod -R u+w "$1" 2>/dev/null
  rm -rf "$1"
}

# Remove what a build leaves behind on any exit path.
_mdv_cleanup() {
  [ -n "${MDV_DIR:-}" ] && rm -rf "${MDV_META}/tmp" "${MDV_DIR}/expand_composer_json.php" "${MDV_DIR}/symlink_project.php" \
    "${MDV_META}/step" "${MDV_META}/error" "${MDV_META}/result" "${MDV_META}/stamp.json.tmp" 2>/dev/null
  [ -z "${DDEV_MODULE_DEVELOPER_SCRIPTS_TMP:-}" ] || rm -rf "${DDEV_MODULE_DEVELOPER_SCRIPTS_TMP}"
}

# Build <variant> for the module at <root> (after
# ddev_module_developer_ci_versions_load for its .gitlab-ci.yml). Skips a
# fresh build unless <force> is 1. Returns 0 on success, 1 on failure (and
# records the status "failed").
#
# Usage: ddev_module_developer_variant_build <root> <variant> [<force>]
ddev_module_developer_variant_build() {
  local root="$1" variant="$2" force="${3:-0}" block="" block_step="preflight" block_fields='{}' note="" rc fd step err line extra
  MDV_VARIANT="${variant}"
  MDV_STARTED_AT="$(date +%s)"
  ddev_module_developer_variants_project "${root}"
  MDV_DIR="$(ddev_module_developer_variant_dir "${variant}")"
  MDV_META="${MDV_DIR}/.module-developer"

  if [ ! -d "${DDEV_MODULE_DEVELOPER_DATA_DIR}" ]; then
    echo "The module-developer volume isn't mounted at ${DDEV_MODULE_DEVELOPER_DATA_DIR}. Run 'ddev restart'." >&2
    return 1
  fi
  if ! mkdir -p "${MDV_DIR%/*}" 2>/dev/null; then
    ddev_module_developer_volume_not_writable >&2
    return 1
  fi
  exec {fd}>"${MDV_DIR%/*}/.${variant}.lock"
  if ! flock -n "${fd}"; then
    echo "A build of ${variant} for ${MDV_PROJECT_NAME} is already running." >&2
    exec {fd}>&-
    return 1
  fi

  _mdv_row "${variant}"
  case "${MDV_ROW_REASON}" in
    "upstream versions unavailable") block="the CI versions are unknown: $(ddev_module_developer_ci_versions_source)" ;;
    CORE_*" is blank" | "DRUPAL_CORE is blank" | "PHP_VERSION is blank" | "SITE_TEMPLATE is blank") block="${MDV_ROW_REASON}, so CI has nothing to build" ;;
    "PHP "*" not in image") block="${MDV_ROW_REASON}: the web container has no php${MDV_ROW_PHP}" ;;
    "CORE_PHP_MAX equals"*) note="CI doesn't run this variant: ${MDV_ROW_REASON}" ;;
  esac
  if [ "${variant}" = "drupal-cms" ]; then
    # The job needs a composer.json with name and type. The drupal_cms file
    # it takes its steps from is only checked against the copy mirrored
    # here, never required, except that CI's job fails when its
    # ci/site-templates-ci-test.sh isn't at DCMS_SOURCE (curl's 404 is
    # ignored, then `chmod +x` fails): a step of the job, not the preflight.
    [ -n "${block}" ] || block="$(_mdv_dcms_package_problem "${root}")"
    if [ -z "${block}" ]; then
      ddev_module_developer_ci_versions_dcms >/dev/null 2>&1 || true
      note="$(ddev_module_developer_ci_versions_dcms_note)"
      if [ "${DDEV_MODULE_DEVELOPER_DCMS_STATUS}" = "missing" ]; then
        block="${note}: ${DDEV_MODULE_DEVELOPER_DCMS_NOTE}"
        block_step="curl ${DDEV_MODULE_DEVELOPER_DCMS_FILE}"
        block_fields="$(jq -n --arg r "${DDEV_MODULE_DEVELOPER_DCMS_REF}" --arg f "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" \
          '{drupal_cms_ref: $r, drupal_cms_file: $f}')"
      fi
    fi
  elif [ -z "${block}" ] && ! ddev_module_developer_ci_versions_scripts; then
    block="the upstream build scripts are unavailable: ${DDEV_MODULE_DEVELOPER_SCRIPTS_NOTE}"
  fi
  MDV_INPUTS="$(_mdv_inputs "${root}" "${variant}")"

  if [ -n "${block}" ]; then
    echo "Can't build ${variant} for ${MDV_PROJECT_NAME}: ${block}" >&2
    # Record the failure, unless that would hide an existing build.
    if [ ! -f "${MDV_META}/stamp.json" ] || [ "$(jq -r '.status' "${MDV_META}/stamp.json" 2>/dev/null)" != "built" ]; then
      _mdv_rm_build "${MDV_DIR}"
      _mdv_write_stamp "${MDV_DIR}" failed "$(jq -n --arg e "${block}" --arg s "${block_step}" --argjson f "${block_fields}" \
        '{error: $e, failed_step: $s} + $f')"
    else
      echo "The existing build is left as it was." >&2
    fi
    _mdv_cleanup
    exec {fd}>&-
    return 1
  fi

  if [ "${force}" != "1" ]; then
    ddev_module_developer_variant_status "${root}" "${variant}"
    if [ "${MDV_STATUS}" = "fresh" ]; then
      echo "${variant} for ${MDV_PROJECT_NAME} is already built and up to date (Drupal ${MDV_INSTALLED}, $(_md_human_age $(( $(date +%s) - MDV_TIME ))) ago). Use --force to rebuild."
      _mdv_cleanup
      exec {fd}>&-
      return 0
    fi
    [ "${MDV_STATUS}" != "stale" ] || echo "Rebuilding: the build is stale (${MDV_REASON})."
  fi

  MDV_PHP_BIN="php${MDV_ROW_PHP}"
  MDV_COMPOSER="$(command -v composer)"
  if [ -z "${MDV_COMPOSER}" ]; then
    echo "composer isn't on PATH in the web container." >&2
    exec {fd}>&-
    return 1
  fi
  mapfile -t MDV_ENV < <(_mdv_composer_env "${variant}" "${MDV_META}/composer-home")

  echo "Building ${variant} for ${MDV_PROJECT_NAME}"
  if [ "${variant}" = "drupal-cms" ]; then
    # CI's job has no terminal, so Composer never asks.
    MDV_ENV+=(COMPOSER_NO_INTERACTION=1)
    echo "  CI's 'Drupal CMS' job: site template ${MDV_ROW_TEMPLATE}:${MDV_ROW_TEMPLATE_VERSION}, PHP ${MDV_ROW_PHP} ($(command -v "${MDV_PHP_BIN}"))"
    echo "  Steps of drupal_cms's ci/site-templates-ci-test.sh ${_MD_DCMS_MIRRORED_REF} (the same as its site-templates.ci.yml ${_MD_DCMS_MIRRORED_INCLUDE_REF}); $(_mdv_dcms_source_line)"
  else
    echo "  Drupal core ${MDV_ROW_CORE}, PHP ${MDV_ROW_PHP} ($(command -v "${MDV_PHP_BIN}")), stability ${MDV_ROW_STABILITY}"
    if [ "${DDEV_MODULE_DEVELOPER_FILES_REPO}@${DDEV_MODULE_DEVELOPER_FILES_REF}" = "${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO}@${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}" ]; then
      echo "  Templates ${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO} @ ${DDEV_MODULE_DEVELOPER_TEMPLATES_REF} (scripts ${DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS})"
    else
      echo "  Templates ${DDEV_MODULE_DEVELOPER_TEMPLATES_REPO} @ ${DDEV_MODULE_DEVELOPER_TEMPLATES_REF}; scripts from ${DDEV_MODULE_DEVELOPER_FILES_REPO} @ ${DDEV_MODULE_DEVELOPER_FILES_REF} (${DDEV_MODULE_DEVELOPER_SCRIPTS_STATUS}), as CI's get-file-via-curl.sh"
    fi
  fi
  echo "  Into ${MDV_DIR}"
  [ -z "${note}" ] || echo "  Note: ${note}"

  _mdv_rm_build "${MDV_DIR}"
  mkdir -p "${MDV_META}/tmp" "${MDV_META}/composer-home"
  _mdv_write_stamp "${MDV_DIR}" building '{}'
  : > "${MDV_META}/result"

  trap '_mdv_write_stamp "${MDV_DIR}" failed "{\"error\": \"interrupted\", \"failed_step\": \"interrupted\"}"; _mdv_cleanup; exit 130' INT TERM
  if [ "${variant}" = "drupal-cms" ]; then
    ( _mdv_dcms_build_steps "${root}" ) 2>&1 | tee "${MDV_META}/build.log"
  else
    ( _mdv_build_steps "${root}" "${variant}" ) 2>&1 | tee "${MDV_META}/build.log"
  fi
  rc="${PIPESTATUS[0]}"
  trap - INT TERM

  if [ "${rc}" -eq 0 ] && [ "${variant}" = "drupal-cms" ]; then
    _mdv_dcms_built "${note}"
    exec {fd}>&-
    return 0
  fi
  if [ "${rc}" -eq 0 ]; then
    local installed core_ref drush
    installed="$(sed -n 's/^installed_core=//p' "${MDV_META}/result")"
    core_ref="$(sed -n 's/^core_ref=//p' "${MDV_META}/result")"
    drush="$(sed -n 's/^drush=//p' "${MDV_META}/result")"
    _mdv_write_stamp "${MDV_DIR}" built "$(jq -n --arg i "${installed}" --arg r "${core_ref}" --arg d "${drush}" \
      --arg p "$(command -v "${MDV_PHP_BIN}")" --argjson t "$(date +%s)" \
      '{installed_core: $i, core_ref: $r, drush: $d, php_binary: $p, built_at: $t}')"
    _mdv_cleanup
    exec {fd}>&-
    echo ""
    echo "Built ${variant} for ${MDV_PROJECT_NAME}: Drupal ${installed}, PHP ${MDV_ROW_PHP}."
    echo "Inspect it with 'ddev variants shell ${variant}'."
    return 0
  fi

  step="$(cat "${MDV_META}/step" 2>/dev/null)"
  err="$(cat "${MDV_META}/error" 2>/dev/null)"
  [ -n "${err}" ] || err="failed at: ${step:-unknown step}"
  line="${err}"
  [ "${#line}" -le 200 ] || line="${line:0:197}..."
  extra='{}'
  # A drupal-cms build records the drupal_cms file it checked, failed or not.
  [ "${variant}" != "drupal-cms" ] || extra="$(jq -n --arg r "${DDEV_MODULE_DEVELOPER_DCMS_REF}" \
    --arg f "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" '{drupal_cms_ref: $r, drupal_cms_file: $f}')"
  _mdv_write_stamp "${MDV_DIR}" failed "$(jq -n --arg e "${line}" --arg s "${step}" --argjson x "${extra}" \
    '{error: $e, failed_step: $s} + $x')"
  _mdv_cleanup
  exec {fd}>&-
  echo "" >&2
  echo "Building ${variant} for ${MDV_PROJECT_NAME} FAILED (${step:-unknown step})." >&2
  echo "The log is ${MDV_META}/build.log; 'ddev variants shell ${variant}' opens the partial build." >&2
  return 1
}

# ---------------------------------------------------------------------------
# Clean, copy, shell
# ---------------------------------------------------------------------------

_mdv_size() {
  du -sh "$1" 2>/dev/null | cut -f1
}

# Remove <variant>'s build of the current module. Returns 1 while it's being
# built.
ddev_module_developer_variant_clean() {
  local variant="$1" dir lock size
  dir="$(ddev_module_developer_variant_dir "${variant}")"
  lock="${dir%/*}/.${variant}.lock"
  if [ ! -e "${dir}" ]; then
    echo "No ${variant} build for ${MDV_PROJECT_NAME}; nothing to remove."
    [ "${variant}" = "drupal-cms" ] && return 0
    ddev_module_developer_variant_db_drop "$(ddev_module_developer_variant_db_name "${MDV_PROJECT_NAME}" "${variant}")"
    return 0
  fi
  if [ -f "${lock}" ] && ! flock -n "${lock}" true 2>/dev/null; then
    echo "A build of ${variant} for ${MDV_PROJECT_NAME} is running; not removing it." >&2
    return 1
  fi
  size="$(_mdv_size "${dir}")"
  _mdv_rm_build "${dir}"
  rm -f "${lock}"
  rmdir "${dir%/*}" 2>/dev/null
  echo "Removed the ${variant} build for ${MDV_PROJECT_NAME} (${size})."
  [ "${variant}" = "drupal-cms" ] && return 0
  ddev_module_developer_variant_db_drop "$(ddev_module_developer_variant_db_name "${MDV_PROJECT_NAME}" "${variant}")"
}

# Remove every variant's build of the current module. Refuses (returns 1)
# while any of them is being built.
ddev_module_developer_variant_clean_module() {
  local mdir v n=0 size
  local -a dbs=()
  for v in "${DDEV_MODULE_DEVELOPER_VARIANTS[@]}"; do
    dbs+=("$(ddev_module_developer_variant_db_name "${MDV_PROJECT_NAME}" "${v}")")
  done
  mdir="${DDEV_MODULE_DEVELOPER_DATA_DIR}/${MDV_PROJECT_NAME}"
  for v in "${DDEV_MODULE_DEVELOPER_BUILDS[@]}"; do
    if [ -f "${mdir}/.${v}.lock" ] && ! flock -n "${mdir}/.${v}.lock" true 2>/dev/null; then
      echo "A build of ${v} for ${MDV_PROJECT_NAME} is running; stop it first." >&2
      return 1
    fi
  done
  for v in "${DDEV_MODULE_DEVELOPER_BUILDS[@]}"; do
    [ -e "${mdir}/${v}" ] && n=$(( n + 1 ))
  done
  if [ "${n}" -eq 0 ]; then
    echo "No builds for ${MDV_PROJECT_NAME}; nothing to remove."
    ddev_module_developer_variant_db_drop "${dbs[@]}"
    return 0
  fi
  size="$(_mdv_size "${mdir}")"
  for v in "${DDEV_MODULE_DEVELOPER_BUILDS[@]}"; do
    _mdv_rm_build "${mdir:?}/${v}"
    rm -f "${mdir}/.${v}.lock"
  done
  # A module named "cache" shares its directory with the upstream cache.
  rmdir "${mdir}" 2>/dev/null
  echo "Removed ${n} build(s) for ${MDV_PROJECT_NAME} (${size})."
  ddev_module_developer_variant_db_drop "${dbs[@]}"
}

# Remove every build in the volume, for every module. With <everything> 1,
# empty the whole volume, the upstream cache included. Refuses (returns 1)
# while any build is running.
ddev_module_developer_variants_clean_everywhere() {
  local everything="${1:-0}" data="${DDEV_MODULE_DEVELOPER_DATA_DIR}" m v n=0 modules=0 size found
  [ -d "${data}" ] || { echo "The module-developer volume isn't mounted at ${data}." >&2; return 1; }
  for m in "${data}"/*/; do
    m="${m%/}"
    for v in "${DDEV_MODULE_DEVELOPER_BUILDS[@]}"; do
      if [ -f "${m}/.${v}.lock" ] && ! flock -n "${m}/.${v}.lock" true 2>/dev/null; then
        echo "A build of ${v} for ${m##*/} is running; stop it first." >&2
        return 1
      fi
    done
  done
  size="$(_mdv_size "${data}")"
  chmod -R u+w "${data}"/*/drupal-cms 2>/dev/null
  if [ "${everything}" = "1" ]; then
    find "${data}" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    echo "Emptied the module-developer volume: every build of every module and the upstream cache (${size})."
    ddev_module_developer_variant_db_drop_all
    return 0
  fi
  for m in "${data}"/*/; do
    m="${m%/}"
    found=""
    for v in "${DDEV_MODULE_DEVELOPER_BUILDS[@]}"; do
      if [ -e "${m}/${v}" ]; then
        _mdv_rm_build "${m:?}/${v}"
        n=$(( n + 1 ))
        found=1
      fi
      rm -f "${m}/.${v}.lock"
    done
    [ -z "${found}" ] || modules=$(( modules + 1 ))
    rmdir "${m}" 2>/dev/null
  done
  echo "Removed ${n} build(s) for ${modules} module(s) from the module-developer volume; the upstream cache is kept. (Volume was ${size}.)"
  ddev_module_developer_variant_db_drop_all
}

# The folder `copy` writes into, created with its own .gitignore.
ddev_module_developer_variant_copies_dir() {
  printf '%s/.ddev/module-developer/variant-copies' "${DDEV_APPROOT}"
}

# Copy <path> (relative to the build root) of <variant>'s build of the current
# module into the project, under variant-copies/<module>/<variant>/<path>.
# Symlinks into the build or the project are rewritten to relative ones that
# resolve from the copy, also on the host. Prints the copy's path relative to
# ${DDEV_APPROOT}.
ddev_module_developer_variant_copy() {
  local variant="$1" path="$2" dir abs rel copies dest_root dest link orig t tabs newabs new
  dir="$(ddev_module_developer_variant_dir "${variant}")"
  if [ ! -d "${dir}" ]; then
    echo "${variant} isn't built for ${MDV_PROJECT_NAME}. Run 'ddev variants build ${variant}' first." >&2
    return 1
  fi
  case "${path}" in
    /*) abs="$(realpath -s -m "${path}")" ;;
    *)  abs="$(realpath -s -m "${dir}/${path}")" ;;
  esac
  case "${abs}/" in
    "${dir}/"*) ;;
    *) echo "${path} isn't inside the ${variant} build (${dir})." >&2; return 1 ;;
  esac
  if [ ! -e "${abs}" ] && [ ! -L "${abs}" ]; then
    echo "${path} doesn't exist in the ${variant} build (${dir})." >&2
    return 1
  fi
  rel="${abs#"${dir}"}"
  rel="${rel#/}"

  copies="$(ddev_module_developer_variant_copies_dir)"
  mkdir -p "${copies}" || return 1
  if [ ! -f "${copies}/.gitignore" ]; then
    printf '%s\n' "# Created by 'ddev variants copy'. Copies of variant builds; never commit them." '*' > "${copies}/.gitignore"
  fi
  dest_root="${copies}/${MDV_PROJECT_NAME}/${variant}"
  if [ -n "${rel}" ]; then dest="${dest_root}/${rel}"; else dest="${dest_root}"; fi
  _mdv_rm_build "${dest}"
  mkdir -p "${dest%/*}"
  if [ -n "${rel}" ]; then
    cp -a "${abs}" "${dest}" || return 1
  else
    mkdir -p "${dest}" && cp -a "${dir}/." "${dest}/" || return 1
    rm -rf "${dest}/.module-developer/composer-home"
  fi

  while IFS= read -r -d '' link; do
    orig="${dir}/${link#"${dest_root}"/}"
    t="$(readlink "${link}")"
    case "${t}" in
      /*) tabs="$(realpath -s -m "${t}")" ;;
      *)  tabs="$(realpath -s -m "${orig%/*}/${t}")" ;;
    esac
    case "${tabs}/" in
      "${dir}/"*) newabs="${dest_root}${tabs#"${dir}"}" ;;
      "${DDEV_APPROOT}/"*) newabs="${tabs}" ;;
      *) continue ;;
    esac
    new="$(_mdv_relpath "${newabs}" "${link%/*}")"
    [ "${new}" = "${t}" ] || ln -sfn "${new}" "${link}"
  done < <(find "${dest}" -type l -print0)

  printf '%s\n' "${dest#"${DDEV_APPROOT}"/}"
}

# Open a shell in <variant>'s build of the current module: the build root as
# the working directory, php${V} as `php`, vendor/bin on PATH, and the
# build's COMPOSER_HOME. Interactive when stdin is a terminal; otherwise
# runs the commands read from stdin.
ddev_module_developer_variant_shell() {
  local variant="$1" dir meta php bin
  dir="$(ddev_module_developer_variant_dir "${variant}")"
  meta="${dir}/.module-developer"
  if [ ! -d "${dir}" ]; then
    echo "${variant} isn't built for ${MDV_PROJECT_NAME}. Run 'ddev variants build ${variant}' first." >&2
    return 1
  fi
  php="$(jq -r '.inputs.php // ""' "${meta}/stamp.json" 2>/dev/null)"
  bin="${meta}/bin"
  mkdir -p "${bin}"
  if [ -n "${php}" ] && command -v "php${php}" >/dev/null 2>&1; then
    ln -sfn "$(command -v "php${php}")" "${bin}/php"
  fi
  # A drupal-cms build's Drupal project is in drupal/, as in CI's job.
  local where="The module is in ${MDV_PROJECT_FOLDER}."
  if [ "${variant}" = "drupal-cms" ] && [ -d "${dir}/drupal" ]; then
    where="The module is linked at $(jq -r '"web/" + (if .package_type == "drupal-recipe" then "../recipes" elif .package_type == "drupal-theme" then "themes/contrib" else "modules/contrib" end) + "/" + (.extension // "?")' "${meta}/stamp.json" 2>/dev/null)."
    dir="${dir}/drupal"
  fi
  cd "${dir}" || return 1
  # DDEV's BASH_ENV (non-interactive shells) and ~/.bashrc rebuild PATH, so
  # the build's PATH is set in an rc file read after them, in both modes.
  cat > "${meta}/shellrc" <<RC
if [[ \$- == *i* ]]; then
  [ -f ~/.bashrc ] && . ~/.bashrc
  PS1="(variant ${variant}) \\w\\\$ "
elif [ -n "${BASH_ENV:-}" ] && [ -f "${BASH_ENV:-}" ]; then
  . "${BASH_ENV:-}"
fi
export PATH="${bin}:${dir}/vendor/bin:\${PATH}"
export COMPOSER_HOME="${meta}/composer-home"
export DDEV_MODULE_DEVELOPER_VARIANT="${variant}"
RC
  if [ -t 0 ]; then
    echo "Shell in the ${variant} build of ${MDV_PROJECT_NAME} (${dir})."
    echo "php is php${php:-?}; vendor/bin is on PATH. ${where} 'exit' to leave."
    exec bash --rcfile "${meta}/shellrc" -i
  fi
  BASH_ENV="${meta}/shellrc" exec bash -s
}

# ---------------------------------------------------------------------------
# Running tools against a build
# ---------------------------------------------------------------------------

# Print what to do about the failed build at <dir> of <variant>, for after
# "… failed (<reason>), so it can't be used.": where its log is. A build the
# preflight refused (failed_step "preflight": a missing php${V}, blank
# versions, no composer.json for drupal-cms) never started and wrote no log,
# so none is named. The reasons with a TROUBLESHOOTING.md entry get a pointer.
# Usage: _mdv_failed_hint <dir> <variant> <reason>
_mdv_failed_hint() {
  local dir="$1" variant="$2" reason="$3" log step
  log="${dir}/.module-developer/build.log"
  step="$(jq -r '.failed_step // ""' "${dir}/.module-developer/stamp.json" 2>/dev/null)"
  if [ "${step}" = "preflight" ]; then
    printf "It was refused before anything was built, so there is no build log. Fix the problem and run 'ddev variants build %s'." "${variant}"
  elif [ -s "${log}" ]; then
    printf "Fix the problem and run 'ddev variants build %s'; the log is %s." "${variant}" "${log}"
  else
    printf "Fix the problem and run 'ddev variants build %s'." "${variant}"
  fi
  case "${reason}" in
    "PHP "*" not in image"*)
      printf " See \"A variant needs a PHP version the web container doesn't have\" in TROUBLESHOOTING.md." ;;
    *"composer.json"*"CI's Drupal CMS job needs"*)
      printf " See \"The drupal-cms build is refused: no name or type\" in TROUBLESHOOTING.md." ;;
    *"has no ci/site-templates-ci-test.sh"*)
      printf " See \"The drupal-cms build fails: drupal_cms has no ci/site-templates-ci-test.sh\" in TROUBLESHOOTING.md." ;;
  esac
}

# Prepare to run a tool against the build at <dir> (MODULE_DEVELOPER_DRUPAL_ROOT),
# as parallel-lint, phpstan and phpunit do through
# ddev_module_developer_drupal_root in init.sh. Everything about the build
# comes from its stamp; the module's CI settings are loaded only to tell
# whether the build is still fresh. Never builds anything.
#
# A build that is missing, failed or being built is refused (prints why on
# stderr, returns 1). A stale one is used, after a warning on stderr. Sets:
#   DDEV_MODULE_DEVELOPER_BUILD           the build root (CI's $CI_PROJECT_DIR)
#   DDEV_MODULE_DEVELOPER_BUILD_VARIANT   the variant
#   DDEV_MODULE_DEVELOPER_BUILD_MODULE    the module (PROJECT_NAME) it is for
#   DDEV_MODULE_DEVELOPER_BUILD_SOURCE    the live module root it was built from
#   DDEV_MODULE_DEVELOPER_BUILD_PROJECT   the module's folder in the build
#                                         (CI's $DRUPAL_PROJECT_FOLDER)
#   DDEV_MODULE_DEVELOPER_BUILD_WEB       the build's web root
#   DDEV_MODULE_DEVELOPER_PHP_CMD         MODULE_DEVELOPER_PHP, else the
#                                         build's php${V}, as a full path
#
# Usage: ddev_module_developer_variant_use <dir>
ddev_module_developer_variant_use() {
  local given="$1" dir stamp variant module source folder web php ci_yml scripts reason
  dir="$(realpath -m "${given}")"
  stamp="${dir}/.module-developer/stamp.json"
  if [ ! -d "${dir}" ]; then
    echo "MODULE_DEVELOPER_DRUPAL_ROOT is ${given}, which doesn't exist. Set it to a build ('ddev variants list' shows them), or use 'ddev variants run'." >&2
    return 1
  fi
  if [ ! -f "${stamp}" ]; then
    echo "MODULE_DEVELOPER_DRUPAL_ROOT is ${given}, which isn't a variant build (it has no .module-developer/stamp.json). Set it to a build ('ddev variants list' shows them), or use 'ddev variants run'." >&2
    return 1
  fi
  variant="$(jq -r '.variant // ""' "${stamp}" 2>/dev/null)"
  module="$(jq -r '.module // ""' "${stamp}" 2>/dev/null)"
  source="$(jq -r '.inputs.source // ""' "${stamp}" 2>/dev/null)"
  folder="$(jq -r '.inputs.project_folder // ""' "${stamp}" 2>/dev/null)"
  web="$(jq -r '.inputs.web_root // ""' "${stamp}" 2>/dev/null)"
  php="$(jq -r '.inputs.php // ""' "${stamp}" 2>/dev/null)"
  if [ "${variant}" = "drupal-cms" ]; then
    echo "MODULE_DEVELOPER_DRUPAL_ROOT is the drupal-cms build, which CI runs no parallel-lint, phpcs, phpstan or phpunit job against. Use 'ddev variants run drupal-cms'." >&2
    return 1
  fi
  if [ -z "${variant}" ] || [ -z "${source}" ] || [ -z "${folder}" ]; then
    echo "${stamp} is incomplete. Rebuild with 'ddev variants build <variant> --force'." >&2
    return 1
  fi
  [ -n "${web}" ] || web="web"
  case "${source}" in
    /*) ;;
    *) source="${DDEV_APPROOT}/${source}" ;;
  esac
  if [ ! -d "${source}" ]; then
    echo "The ${variant} build of ${module} was built from ${source#"${DDEV_APPROOT}"/}, which no longer exists. Remove it with 'ddev variants clean --everywhere' or rebuild from the module." >&2
    return 1
  fi

  # Whether it's fresh: the same comparison `ddev variants list` makes. The
  # upstream scripts' hashes come from the cache only (no download here).
  ci_yml="$(ddev_module_developer_find_ci_yml "${source}")"
  : "${DDEV_MODULE_DEVELOPER_CONNECT_TIMEOUT:=2}" "${DDEV_MODULE_DEVELOPER_MAX_TIME:=10}"
  ddev_module_developer_ci_versions_load "${ci_yml}"
  ddev_module_developer_variants_project "${source}"
  scripts="$(ddev_module_developer_ci_versions_scripts_cache_dir)"
  [ -s "${scripts}/expand_composer_json.php" ] && DDEV_MODULE_DEVELOPER_SCRIPTS_DIR="${scripts}"
  ddev_module_developer_variant_status "${source}" "${variant}" "${dir}"
  case "${MDV_STATUS}" in
    fresh) ;;
    stale)
      echo "Warning: the ${variant} build of ${module} is stale (${MDV_REASON}). Results may differ from CI; rebuild it with 'ddev variants build ${variant}'." >&2
      ;;
    building)
      echo "The ${variant} build of ${module} is being built right now. Run this again when 'ddev variants build ${variant}' has finished." >&2
      return 1
      ;;
    *)
      reason="${MDV_REASON:+ (${MDV_REASON})}"
      echo "The ${variant} build of ${module} failed${reason}, so it can't be used. $(_mdv_failed_hint "${dir}" "${variant}" "${MDV_REASON}")" >&2
      return 1
      ;;
  esac

  if [ -n "${MODULE_DEVELOPER_PHP:-}" ]; then
    DDEV_MODULE_DEVELOPER_PHP_CMD="$(ddev_module_developer_php_cmd "${MODULE_DEVELOPER_PHP}")" || return 1
  elif [ -n "${php}" ] && DDEV_MODULE_DEVELOPER_PHP_CMD="$(command -v "php${php}" 2>/dev/null)"; then
    :
  else
    echo "The ${variant} build of ${module} needs PHP ${php:-?}, and php${php} isn't in the web container." >&2
    return 1
  fi

  DDEV_MODULE_DEVELOPER_BUILD="${dir}"
  DDEV_MODULE_DEVELOPER_BUILD_VARIANT="${variant}"
  DDEV_MODULE_DEVELOPER_BUILD_MODULE="${module:-${MDV_PROJECT_NAME}}"
  DDEV_MODULE_DEVELOPER_BUILD_SOURCE="${source}"
  DDEV_MODULE_DEVELOPER_BUILD_PROJECT="${dir}/${folder}"
  DDEV_MODULE_DEVELOPER_BUILD_WEB="${dir}/${web}"
}

# ---------------------------------------------------------------------------
# The database a build's phpunit runs use
# ---------------------------------------------------------------------------
#
# CI gives each phpunit job a fresh database container of _TARGET_DB_TYPE
# (mysql, mariadb, pgsql) or SQLite (`.simpletest-db` in main.yml). Here each
# build gets a database of its own on the project's DDEV db server,
# variant_<module>__<variant> (created as root for MySQL and MariaDB, then
# granted to the `db` user Drupal connects as; DDEV's `db` user can't create
# databases, and is a superuser on PostgreSQL), whatever the server's engine:
# `checks` warns where it differs from CI's. _TARGET_DB_TYPE sqlite means
# SQLite in the build, at CI's sites/default/files/db.sqlite. The developer's
# SIMPLETEST_DB is never used. A database stays until `ddev variants clean`
# drops it with its build.

_MDV_DB_HOST="db"
_MDV_DB_ROOT_PASS="root"   # DDEV's fixed MySQL/MariaDB root password
_MDV_DB_USER="db"
_MDV_DB_PASS="db"

# Print the database name for <module>'s <variant> build:
# variant_<module>__<variant>, lowercase, with anything but [a-z0-9_] as "_"
# and "-" in the variant name as "_". Names longer than 63 characters (the
# PostgreSQL limit; MySQL's is 64) keep the start of the module name and add
# a hash of the whole of it, so they always end in __<variant>.
#
# Usage: ddev_module_developer_variant_db_name <module> <variant>
ddev_module_developer_variant_db_name() {
  local module v name hash keep
  module="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_]/_/g')"
  v="${2//-/_}"
  name="variant_${module}__${v}"
  if [ "${#name}" -gt 63 ]; then
    hash="$(printf '%s' "$1" | sha256sum | cut -c1-8)"
    keep=$(( 63 - 19 - ${#v} ))
    name="variant_${module:0:${keep}}_${hash}__${v}"
  fi
  printf '%s' "${name}"
}

# Print the project's DDEV database server as "<engine> <version>" (mysql,
# mariadb or pgsql), from DDEV_DATABASE, or nothing when it isn't set.
_mdv_db_server() {
  if [[ "${DDEV_DATABASE:-}" =~ ^([a-z]+):([0-9][0-9.]*) ]]; then
    case "${BASH_REMATCH[1]}" in
      postgres) echo "pgsql ${BASH_REMATCH[2]}" ;;
      *)        echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}" ;;
    esac
  fi
}

# Run SQL on the db server as root (MySQL/MariaDB). The client's option files
# (the web container's ~/.my.cnf logs in as db) are ignored.
_mdv_mysql_root() {
  mysql --no-defaults --connect-timeout=5 -h "${_MDV_DB_HOST}" -u root --password="${_MDV_DB_ROOT_PASS}" -N -B "$@"
}

# Run SQL on the db server as db (PostgreSQL), connected to the db database.
_mdv_psql() {
  PGPASSWORD="${_MDV_DB_PASS}" PGCONNECT_TIMEOUT=5 psql -h "${_MDV_DB_HOST}" -U "${_MDV_DB_USER}" -d db -v ON_ERROR_STOP=1 -tAq "$@"
}

# A database name as a GRANT/REVOKE pattern: "_" is a wildcard there.
_mdv_grant_name() {
  printf '%s' "${1//_/\\_}"
}

# Print a variable as <variant>'s phpunit job sees it: the project's
# `variables:` for that job (`phpunit (next minor)`; `phpunit` for current),
# else for `phpunit:`, which the variant jobs extend, else the pipeline's
# globals (the project's top-level, main.yml's and upstream's). Call after
# ddev_module_developer_ci_versions_load for <ci yml>.
#
# Usage: ddev_module_developer_variant_phpunit_var <ci yml> <variant> <NAME>
ddev_module_developer_variant_phpunit_var() {
  ddev_module_developer_ci_tool_var "$1" phpunit "$2" "$3"
}

# CI's browser for FunctionalJavascript tests: main.yml's .test-variables
# (read at default-ref commit 293f46e0) define both values, and
# .phpunit-webdriver-variables uses the legacy one for core up to 11.0, the
# default one otherwise, only when MINK_DRIVER_ARGS_WEBDRIVER is blank. The
# URLs are CI's service hosts; locally the WebDriver's URL replaces them.
_MDV_MINK_DEFAULT='["chrome", {"browserName":"chrome", "goog:chromeOptions":{"w3c": true, "args":["--no-sandbox","--ignore-certificate-errors", "--allow-insecure-localhost", "--headless", "--dns-prefetch-disable"]}}, "http://selenium:4444"]'
_MDV_MINK_LEGACY='["chrome", {"browserName":"chrome","goog:chromeOptions":{"args":["--disable-dev-shm-usage","--disable-gpu","--headless","--dns-prefetch-disable"]}}, "http://localhost:9515"]'

# Print the MINK_DRIVER_ARGS_WEBDRIVER for FunctionalJavascript tests against
# the build set up by ddev_module_developer_variant_use: CI's (the variant's
# phpunit job's MINK_DRIVER_ARGS_WEBDRIVER from <ci yml>, else main.yml's
# value for <installed core>), with its URL (third element) replaced by <url>.
# A value that isn't a JSON array is printed as it is.
#
# Usage: ddev_module_developer_variant_webdriver_args <ci yml> <installed core> <url>
ddev_module_developer_variant_webdriver_args() {
  local yml="$1" core="$2" url="$3" args
  args="$(ddev_module_developer_variant_phpunit_var "${yml}" "${DDEV_MODULE_DEVELOPER_BUILD_VARIANT}" MINK_DRIVER_ARGS_WEBDRIVER)"
  if [ -z "${args}" ]; then
    if [[ ${core} =~ ^(8|9|10|11\.0) ]]; then
      args="${_MDV_MINK_LEGACY}"
    else
      args="${_MDV_MINK_DEFAULT}"
    fi
  fi
  printf '%s' "${args}" | jq -ce --arg url "${url}" 'if type == "array" then .[2] = $url else error end' 2>/dev/null \
    || printf '%s\n' "${args}"
}

# Print the browser service CI's <variant> phpunit job (current for the
# site's) sends FunctionalJavascript tests to, for <core>, as one
# "<kind><TAB><value>" line. main.yml (read at default-ref commit 293f46e0)
# starts two services, .with-chrome (selenium/standalone-chrome:<tag>, alias
# selenium) and .with-chrome-legacy (a chromedriver image, alias chrome); the
# URL in the job's MINK_DRIVER_ARGS_WEBDRIVER (see
# ddev_module_developer_variant_webdriver_args) says which:
#   image <name>   the service's image, its $VARs expanded
#   own <url>      a URL that is neither service
#   unknown        main.yml couldn't be read
# Call after ddev_module_developer_ci_versions_load for <ci yml>.
#
# Usage: _mdv_ci_browser <ci yml> <variant> <core>
_mdv_ci_browser() {
  local yml="$1" variant="$2" core="$3" args url key main image
  args="$(ddev_module_developer_variant_phpunit_var "${yml}" "${variant}" MINK_DRIVER_ARGS_WEBDRIVER)"
  if [ -z "${args}" ]; then
    if [[ ${core} =~ ^(8|9|10|11\.0) ]]; then
      args="${_MDV_MINK_LEGACY}"
    else
      args="${_MDV_MINK_DEFAULT}"
    fi
  fi
  url="$(printf '%s' "${args}" | jq -r '.[2] // empty | strings' 2>/dev/null)"
  case "${url}" in
    http://selenium:4444 | http://selenium:4444/*) key=".with-chrome" ;;
    http://localhost:9515 | http://localhost:9515/* | http://chrome:9515 | http://chrome:9515/*) key=".with-chrome-legacy" ;;
    *) printf 'own\t%s\n' "${url:-${args}}"; return 0 ;;
  esac
  if main="$(ddev_module_developer_ci_file includes/include.drupalci.main.yml)" \
    && image="$(yq -r ".[\"${key}\"].name // \"\"" "${main}" 2>/dev/null)" && [ -n "${image}" ]; then
    printf 'image\t%s\n' "$(_md_expand "${variant}" "${image}")"
  else
    printf 'unknown\t\n'
  fi
}

# Print the environment line(s) comparing the browser FunctionalJavascript
# tests used here (ddev_module_developer_webdriver_browser) with CI's
# (_mdv_ci_browser), for the phpunit runs given as <name>|<variant>|<core>
# (<name> "site", or the build's variant). The major versions are compared,
# so Chromium and Chrome of one version match. Runs with the same result
# share a line: `⚠` when CI's image is pinned to another major version, `-`
# when it isn't pinned (the legacy chromedriver image), the job uses a
# WebDriver of its own, or main.yml can't be read. One `-` line when the
# local WebDriver doesn't report its version.
#
# Usage: ddev_module_developer_browser_lines <ci yml> <run>...
ddev_module_developer_browser_lines() {
  local yml="$1" here here_major run name variant core kind value tag ci_name key names site builds
  local -A key_site=() key_builds=()
  local keys=()
  shift
  [ "$#" -gt 0 ] || return 0
  ddev_module_developer_webdriver || return 0
  here="$(ddev_module_developer_webdriver_browser)"
  if [ -z "${here}" ]; then
    echo "  -  Browser not compared with CI  (the WebDriver at ${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL} doesn't report its version)"
    return 0
  fi
  here_major="${here##* }"
  here_major="${here_major%%.*}"
  for run in "$@"; do
    IFS='|' read -r name variant core <<<"${run}"
    IFS=$'\t' read -r kind value <<<"$(_mdv_ci_browser "${yml}" "${variant}" "${core}")"
    case "${kind}" in
      image)
        tag="${value##*:}"
        [ "${tag}" != "${value}" ] || tag=""
        if [[ ${tag} =~ ^([0-9]+) ]]; then
          [ "${BASH_REMATCH[1]}" != "${here_major}" ] || continue
          case "${value}" in
            *chromium*) ci_name="Chromium" ;;
            *firefox*) ci_name="Firefox" ;;
            *) ci_name="Chrome" ;;
          esac
          key="⚠|CI uses ${ci_name} ${tag} (${value})"
        else
          key="-|CI's image, ${value}, isn't pinned to a version"
        fi
        ;;
      own) key="-|CI's phpunit job sends them to ${value} (MINK_DRIVER_ARGS_WEBDRIVER)" ;;
      *) key="-|CI's browser is unknown: the templates' main.yml couldn't be read" ;;
    esac
    [ -n "${key_site[${key}]+x}${key_builds[${key}]+x}" ] || keys+=("${key}")
    if [ "${name}" = "site" ]; then
      key_site["${key}"]=1
    else
      case "${name}" in max-php) name="max PHP" ;; *) name="${name//-/ }" ;; esac
      key_builds["${key}"]+="${key_builds[${key}]:+, }${name}"
    fi
  done
  for key in "${keys[@]}"; do
    site="${key_site[${key}]:+the site}"
    builds="${key_builds[${key}]:-}"
    case "${builds}" in
      "") ;;
      *", "*) builds="the ${builds%, *} and ${builds##*, } builds" ;;
      *) builds="the ${builds} build" ;;
    esac
    names="${site}${site:+${builds:+ and }}${builds}"
    if [ "${key%%|*}" = "⚠" ]; then
      echo "  ⚠  Browser ${here} for ${names} (the WebDriver at ${DDEV_MODULE_DEVELOPER_WEBDRIVER_URL}); ${key#*|}"
    else
      echo "  -  Browser for ${names} not compared with CI  (${here} here; ${key#*|})"
    fi
  done
}

# Print the database <variant>'s phpunit runs use, as "<engine> <version>"
# (sqlite -, or the db server's), for <ci yml>'s _TARGET_DB_TYPE. Nothing when
# it isn't SQLite and DDEV_DATABASE isn't set.
#
# Usage: ddev_module_developer_variant_db_kind <ci yml> <variant>
ddev_module_developer_variant_db_kind() {
  if [ "$(ddev_module_developer_variant_phpunit_var "$1" "$2" _TARGET_DB_TYPE)" = "sqlite" ]; then
    echo "sqlite -"
  else
    _mdv_db_server
  fi
}

# Set up the database for phpunit runs against the build set up by
# ddev_module_developer_variant_use, and set:
#   MDV_DB_URL    the SIMPLETEST_DB to use
#   MDV_DB_LABEL  what it is, for the run's first line
# Creates the database when it doesn't exist. When the server can't be
# reached, or the database can't be created, the build's SQLite file is used,
# with a warning on stderr. Never fails.
#
# Usage: ddev_module_developer_variant_db <ci yml>
ddev_module_developer_variant_db() {
  local yml="$1" web="${DDEV_MODULE_DEVELOPER_BUILD_WEB}" server engine version name err="" grant
  local sqlite="sqlite://localhost/${web}/sites/default/files/db.sqlite"
  MDV_DB_URL="${sqlite}"
  MDV_DB_LABEL="SQLite (${web}/sites/default/files/db.sqlite)"
  if [ "$(ddev_module_developer_variant_phpunit_var "${yml}" "${DDEV_MODULE_DEVELOPER_BUILD_VARIANT}" _TARGET_DB_TYPE)" = "sqlite" ]; then
    MDV_DB_LABEL+=", as _TARGET_DB_TYPE is sqlite"
    return 0
  fi
  server="$(_mdv_db_server)"
  if [ -z "${server}" ]; then
    echo "Warning: DDEV_DATABASE isn't set, so the ${DDEV_MODULE_DEVELOPER_BUILD_VARIANT} build's tests use SQLite instead of a database on the db server." >&2
    return 0
  fi
  engine="${server%% *}"
  version="${server#* }"
  name="$(ddev_module_developer_variant_db_name "${DDEV_MODULE_DEVELOPER_BUILD_MODULE}" "${DDEV_MODULE_DEVELOPER_BUILD_VARIANT}")"
  case "${engine}" in
    pgsql)
      if ! command -v psql >/dev/null 2>&1; then
        err="psql isn't installed in the web container"
      elif [ "$(_mdv_psql -c "SELECT 1 FROM pg_database WHERE datname = '${name}'" 2>&1)" != "1" ]; then
        err="$(_mdv_psql -c "CREATE DATABASE \"${name}\"" 2>&1)" && err=""
      fi
      [ -n "${err}" ] || MDV_DB_URL="pgsql://${_MDV_DB_USER}:${_MDV_DB_PASS}@${_MDV_DB_HOST}/${name}"
      ;;
    *)
      grant="$(_mdv_grant_name "${name}")"
      if ! command -v mysql >/dev/null 2>&1; then
        err="mysql isn't installed in the web container"
      else
        err="$(_mdv_mysql_root -e "CREATE DATABASE IF NOT EXISTS \`${name}\`; GRANT ALL PRIVILEGES ON \`${grant}\`.* TO '${_MDV_DB_USER}'@'%';" 2>&1)" && err=""
      fi
      [ -n "${err}" ] || MDV_DB_URL="mysql://${_MDV_DB_USER}:${_MDV_DB_PASS}@${_MDV_DB_HOST}/${name}"
      ;;
  esac
  if [ -n "${err}" ]; then
    echo "Warning: couldn't create the database ${name} on the db server (${err##*$'\n'}), so the ${DDEV_MODULE_DEVELOPER_BUILD_VARIANT} build's tests use SQLite. See TROUBLESHOOTING.md in ddev-module-developer." >&2
    return 0
  fi
  MDV_DB_LABEL="$(_md_db_label "${engine}") ${version} database ${name}"
}

# Drop the named build databases, and the grants on them, from the db
# server; say which existed. Quiet when there is no db server to ask; a
# warning (never a failure) when it can't be reached.
#
# Usage: ddev_module_developer_variant_db_drop <name>...
ddev_module_developer_variant_db_drop() {
  local server engine name existing out
  [ "$#" -gt 0 ] || return 0
  server="$(_mdv_db_server)"
  [ -n "${server}" ] || return 0
  engine="${server%% *}"
  case "${engine}" in
    pgsql)
      command -v psql >/dev/null 2>&1 || return 0
      if ! existing="$(_mdv_psql -c "SELECT datname FROM pg_database WHERE datname LIKE 'variant\_%'" 2>&1)"; then
        echo "Warning: couldn't reach the db server to drop the build databases (${existing##*$'\n'})." >&2
        return 0
      fi
      ;;
    *)
      command -v mysql >/dev/null 2>&1 || return 0
      if ! existing="$(_mdv_mysql_root -e "SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'variant\\_%'" 2>&1)"; then
        echo "Warning: couldn't reach the db server to drop the build databases (${existing##*$'\n'})." >&2
        return 0
      fi
      ;;
  esac
  for name in "$@"; do
    if [ "${engine}" != "pgsql" ]; then
      # A grant outlives its database; revoke it whether or not the database
      # is still there (an error just means there was none).
      _mdv_mysql_root -e "REVOKE ALL PRIVILEGES ON \`$(_mdv_grant_name "${name}")\`.* FROM '${_MDV_DB_USER}'@'%'" >/dev/null 2>&1
    fi
    grep -qxF -- "${name}" <<< "${existing}" || continue
    if [ "${engine}" = "pgsql" ]; then
      out="$(_mdv_psql -c "DROP DATABASE IF EXISTS \"${name}\"" 2>&1)"
    else
      out="$(_mdv_mysql_root -e "DROP DATABASE IF EXISTS \`${name}\`" 2>&1)"
    fi
    if [ $? -eq 0 ]; then
      echo "Dropped the database ${name}."
    else
      echo "Warning: couldn't drop the database ${name} (${out##*$'\n'})." >&2
    fi
  done
}

# Drop every build database on the db server: every variant_<…>__<variant>.
ddev_module_developer_variant_db_drop_all() {
  local server engine list v alt
  local -a names=()
  server="$(_mdv_db_server)"
  [ -n "${server}" ] || return 0
  engine="${server%% *}"
  alt="$(printf '%s|' "${DDEV_MODULE_DEVELOPER_VARIANTS[@]//-/_}")"
  alt="${alt%|}"
  if [ "${engine}" = "pgsql" ]; then
    command -v psql >/dev/null 2>&1 || return 0
    list="$(_mdv_psql -c "SELECT datname FROM pg_database WHERE datname LIKE 'variant\_%'" 2>/dev/null)"
  else
    command -v mysql >/dev/null 2>&1 || return 0
    list="$(_mdv_mysql_root -e "SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'variant\\_%'" 2>/dev/null)"
  fi
  while IFS= read -r v; do
    [[ "${v}" =~ ^variant_.+__(${alt})$ ]] && names+=("${v}")
  done <<< "${list}"
  ddev_module_developer_variant_db_drop "${names[@]}"
}

# ---------------------------------------------------------------------------
# Next major: CI's core_version_requirement rewrite, on copies in the build
# ---------------------------------------------------------------------------
#
# CI's `phpstan (next major)` and `phpunit (next major)` jobs start with
# `.amend-core-requirements-next-major` (main.yml @ 293f46e0): every
# *.info.yml under $DRUPAL_PROJECT_FOLDER (`find -L`) gets
#   sed -i "/\^$DRUPAL_NEXT_MAJOR/! s/\(core_version_requirement\)\(.*\)/\1: \^$DRUPAL_NEXT_MAJOR/"
# In a build those files are links to the live module, or are reached through
# a linked directory. So each file the expression would change is replaced
# with a patched copy: every linked directory on its path becomes a real
# directory of links to that directory's entries, and the file's own link (or,
# with _COMPOSER_SYMLINK "0", the copied file, after a backup) becomes the
# patched copy. Each change is written to a journal before it is made, and
# ddev_module_developer_variant_amend_restore undoes them in reverse order.
# The live module is never written to. A journal left by a run that was
# killed is undone before the next rewrite. A lock keeps two runs from
# rewriting the same build at once.

_MDV_AMEND_JOURNAL=".module-developer/next-major-amend"
_MDV_AMEND_BACKUP=".module-developer/next-major-backup"
_MDV_AMEND_FD=""

# Replace the directory link <link> (in the build) with a real directory of
# relative links to its target's entries. Journalled first.
_mdv_amend_unfold() {
  local link="$1" journal="$2" target real e
  target="$(readlink "${link}")" || return 1
  real="$(realpath -e "${link}")" && [ -d "${real}" ] || return 1
  printf 'link\t%s\t%s\n' "${link}" "${target}" >> "${journal}" || return 1
  rm -f "${link}" && mkdir "${link}" || return 1
  while IFS= read -r -d '' e; do
    ln -s "$(_mdv_relpath "${e}" "${link}")" "${link}/${e##*/}" || return 1
  done < <(find "${real}" -mindepth 1 -maxdepth 1 -print0)
}

# Rewrite <base>/<rel> (a path in the build) with CI's sed expression for
# <major>, journalled; the linked directories on its way become real ones.
# Returns 0 when the file changed, 2 when the expression changes nothing,
# and 1 (having said why on stderr) when it can't.
#
# Usage: _mdv_amend_file <base> <rel> <major>
_mdv_amend_file() {
  local base="$1" rel="$2" major="$3" build="${DDEV_MODULE_DEVELOPER_BUILD}" journal backup phys cur part file tmp n
  local -a parts
  journal="${build}/${_MDV_AMEND_JOURNAL}"
  backup="${build}/${_MDV_AMEND_BACKUP}"
  phys="$(realpath -e "${build}")" || return 1
  file="${base}/${rel}"
  tmp="${build}/.module-developer/tmp/next-major.info.yml"
  sed "/\^${major}/! s/\(core_version_requirement\)\(.*\)/\1: \^${major}/" "${file}" > "${tmp}" || return 1
  if cmp -s "${file}" "${tmp}"; then
    rm -f "${tmp}"
    return 2
  fi
  # Make every directory on the way a real one in the build.
  IFS=/ read -r -a parts <<< "${rel}"
  cur="${base}"
  for part in "${parts[@]:0:${#parts[@]}-1}"; do
    cur="${cur}/${part}"
    if [ -L "${cur}" ]; then
      _mdv_amend_unfold "${cur}" "${journal}" || { echo "Could not replace the link ${cur} in the build." >&2; return 1; }
    fi
  done
  file="${cur}/${parts[-1]}"
  case "$(realpath -e "${cur}")/" in
    "${phys}/"*) ;;
    *) echo "Refusing to change ${file}: it isn't inside the build." >&2; return 1 ;;
  esac
  if [ -L "${file}" ]; then
    printf 'link\t%s\t%s\n' "${file}" "$(readlink "${file}")" >> "${journal}" || return 1
  else
    mkdir -p "${backup}" || return 1
    n="$(find "${backup}" -mindepth 1 -maxdepth 1 | wc -l)"
    n=$(( n + 1 ))
    cp -p "${file}" "${backup}/${n}" || return 1
    printf 'file\t%s\t%s\n' "${file}" "${backup}/${n}" >> "${journal}" || return 1
  fi
  mv -f "${tmp}" "${file}" || return 1
}

# Apply CI's next-major rewrite to the build set up by
# ddev_module_developer_variant_use. Prints what changed. Returns 1 (having
# said why on stderr) when it can't; the caller then restores. Call
# ddev_module_developer_variant_amend_restore on every exit path afterwards.
#
# Usage: ddev_module_developer_variant_amend_next_major
ddev_module_developer_variant_amend_next_major() {
  local build="${DDEV_MODULE_DEVELOPER_BUILD}" folder="${DDEV_MODULE_DEVELOPER_BUILD_PROJECT}"
  local major journal rel fd rc
  local -a changed=() infos=()
  journal="${build}/${_MDV_AMEND_JOURNAL}"
  major="$(ddev_module_developer_ci_versions_var next-major DRUPAL_NEXT_MAJOR)"
  if [ -z "${major}" ]; then
    echo "DRUPAL_NEXT_MAJOR is unknown ($(ddev_module_developer_ci_versions_source)), so CI's core_version_requirement rewrite for next major can't be made." >&2
    return 1
  fi

  exec {fd}>"${build}/.module-developer/next-major-amend.lock" || return 1
  _MDV_AMEND_FD="${fd}"
  if ! flock -n "${fd}"; then
    echo "Waiting for another next-major run on this build to finish…" >&2
    flock "${fd}" || return 1
  fi
  [ ! -f "${journal}" ] || ddev_module_developer_variant_amend_restore keep-lock || return 1

  mkdir -p "${build}/.module-developer/tmp" || return 1
  : > "${journal}" || return 1
  # The whole list first: the loop below replaces links find would follow.
  mapfile -d '' -t infos < <(cd "${folder}" && find -L . -name '*.info.yml' -print0 2>/dev/null | sort -z)
  for rel in "${infos[@]}"; do
    rel="${rel#./}"
    rc=0
    _mdv_amend_file "${folder}" "${rel}" "${major}" || rc=$?
    case "${rc}" in
      0) changed+=("${rel}") ;;
      2) ;;
      *) return 1 ;;
    esac
  done

  if [ "${#changed[@]}" -gt 0 ]; then
    printf 'Next major: core_version_requirement set to ^%s, as CI does, in %s (copies in the build; the module is unchanged)\n' \
      "${major}" "$(printf '%s, ' "${changed[@]}" | sed 's/, $//')"
  fi
}

# CI's `phpunit (next major)` job then runs
# `.amend-dependents-core-compatibility-next-major` (main.yml @ 293f46e0):
# when _LENIENT_ALLOW_LIST is set and _PHPUNIT_LENIENT_COMPATIBILITY is "1",
# the same expression is applied, from the web root, to
#   find . -regextype egrep -iregex ".*/($PATTERN)[a-z_]*\.info\.yml" | grep -v '/tests/'
# where PATTERN is the allow list without spaces, commas as "|". So the
# projects the module depends on (and their submodules) claim next-major
# compatibility too, and can be installed. Done the same way, on copies in
# the build, in the same journal, after ddev_module_developer_variant_amend_next_major
# (which takes the lock). phpstan's job doesn't have this step.
#
# Usage: ddev_module_developer_variant_amend_dependents <ci yml>
ddev_module_developer_variant_amend_dependents() {
  local yml="$1" web="${DDEV_MODULE_DEVELOPER_BUILD_WEB}" lenient compat major pattern rel rc
  local -a changed=() infos=()
  lenient="$(ddev_module_developer_variant_phpunit_var "${yml}" next-major _LENIENT_ALLOW_LIST)"
  [ -n "${lenient}" ] || lenient="$(ddev_module_developer_variant_phpunit_var "${yml}" next-major LENIENT_ALLOW_LIST)"
  compat="$(ddev_module_developer_variant_phpunit_var "${yml}" next-major _PHPUNIT_LENIENT_COMPATIBILITY)"
  [ -n "${lenient}" ] && [ "${compat}" = "1" ] || return 0
  major="$(ddev_module_developer_ci_versions_var next-major DRUPAL_NEXT_MAJOR)"
  [ -n "${major}" ] || return 1
  pattern="$(printf '%s' "${lenient}" | sed -e 's/ //g' -e 's/,/|/g')"
  mapfile -t infos < <(cd "${web}" && find . -regextype egrep -iregex ".*/(${pattern})[a-z_]*\.info\.yml" 2>/dev/null | grep -v '/tests/' | sort)
  for rel in "${infos[@]}"; do
    [ -n "${rel}" ] || continue
    rel="${rel#./}"
    rc=0
    _mdv_amend_file "${web}" "${rel}" "${major}" || rc=$?
    case "${rc}" in
      0) changed+=("${MDV_WEB_ROOT:-${web##*/}}/${rel}") ;;
      2) ;;
      *) return 1 ;;
    esac
  done
  if [ "${#changed[@]}" -gt 0 ]; then
    printf 'Next major: core_version_requirement set to ^%s for the _LENIENT_ALLOW_LIST projects, as CI does (_PHPUNIT_LENIENT_COMPATIBILITY), in %s (copies in the build)\n' \
      "${major}" "$(printf '%s, ' "${changed[@]}" | sed 's/, $//')"
  fi
}

# Undo ddev_module_developer_variant_amend_next_major for the build (default
# DDEV_MODULE_DEVELOPER_BUILD), from its journal, and release the lock
# (unless <keep-lock>). Safe to call more than once. Returns 1 when something
# couldn't be put back.
#
# Usage: ddev_module_developer_variant_amend_restore [keep-lock]
ddev_module_developer_variant_amend_restore() {
  local build="${DDEV_MODULE_DEVELOPER_BUILD}" journal kind path arg rc=0
  journal="${build}/${_MDV_AMEND_JOURNAL}"
  if [ -n "${build}" ] && [ -f "${journal}" ]; then
    while IFS=$'\t' read -r kind path arg; do
      case "${path}" in
        "${build}/"?*) ;;
        *) continue ;;
      esac
      case "${kind}" in
        link) rm -rf -- "${path}" && ln -s -- "${arg}" "${path}" || rc=1 ;;
        file) if [ -f "${arg}" ]; then mv -f -- "${arg}" "${path}" || rc=1; fi ;;
      esac
    done < <(tac "${journal}")
    if [ "${rc}" -eq 0 ]; then
      rm -rf "${journal}" "${build}/${_MDV_AMEND_BACKUP}" "${build}/.module-developer/tmp/next-major.info.yml"
      rmdir "${build}/.module-developer/tmp" 2>/dev/null
    else
      echo "Could not restore every file the next-major rewrite changed in ${build}. Rebuild it with 'ddev variants build next-major --force'." >&2
    fi
  fi
  if [ "${1:-}" != "keep-lock" ] && [ -n "${_MDV_AMEND_FD}" ]; then
    exec {_MDV_AMEND_FD}>&-
    _MDV_AMEND_FD=""
  fi
  return "${rc}"
}

# ---------------------------------------------------------------------------
# The Drupal CMS job: `ddev variants build drupal-cms` and `run drupal-cms`
# ---------------------------------------------------------------------------
#
# CI's `Drupal CMS` job (main.yml @ 293f46e0, 1.17.7) resolves DCMS_SOURCE
# with get-dcms-tag.php and sources drupal_cms's ci/site-templates-ci-test.sh
# at that ref; before 1.17.7 it ran `.cms-site-template-base` from drupal_cms's
# site-templates.ci.yml, which main.yml included at a pinned tag (see
# ddev_module_developer_ci_versions_dcms). The two have the same steps, in the
# same order. They are mirrored here as read in ci/site-templates-ci-test.sh
# at tag 2.3.0 (_MD_DCMS_MIRRORED_REF) and site-templates.ci.yml at tag
# 2.2.10 (_MD_DCMS_MIRRORED_INCLUDE_REF); ddev_module_developer_ci_versions_dcms_note
# says when the file CI would use now differs. The ref is recorded in the
# stamp, not compared: the steps don't use it. The job is one script; here
# it is split in two:
#
#   build (`ddev variants build drupal-cms`): the composer steps.
#     (curl ci/site-templates-ci-test.sh at DCMS_SOURCE: a 404 fails the
#     build, as CI's job then fails at `chmod +x`)
#     test -f composer.json
#     mv ./* $PACKAGE_DIR                    the module's top-level entries,
#                                            dotfiles left out, linked into
#                                            <build>/package (as other builds
#                                            link them; gitignored ones left
#                                            out too, as a clone has none)
#     composer create-project drupal/recommended-project drupal --no-install
#     composer repository add $EXTENSION_NAME path $PACKAGE_DIR
#     composer require --no-install "$PACKAGE_NAME:@dev" \
#       "$SITE_TEMPLATE:${SITE_TEMPLATE_VERSION:-@stable}" drush/drush
#     composer remove --no-update drupal/core-recipe-unpack
#     composer install
#   run (`ddev variants run drupal-cms`, and checks' Drupal CMS line): the
#   rest, on a fresh web/sites/default each time, so changes to the module
#   are tested without a rebuild.
#     drush site:install --db-url=sqlite://localhost/db.sqlite --yes \
#       ../recipes/<template>
#     drush pm:enable | theme:install | recipe, by the package type
#     drush serve 8888 &; sleep 2           here: a random port, waited for
#     curl --fail --location each of ${PAGES:-"/" "/user/login"}
#
# Every command runs with php${V} (PHP_VERSION as the job sees it) first on
# PATH as `php`, so `#!/usr/bin/env php` scripts and drush serve's `php -S`
# use CI's PHP, not the web container's. Layout of the build:
#   <build>/package/          CI's $PACKAGE_DIR
#   <build>/drupal/           the Drupal project
#   <build>/.module-developer/  stamp.json, build.log, composer-home/, bin/php,
#                               sites-default/ (web/sites/default as built),
#                               run.lock, drush-serve.log

# Print why the module at <root> can't be a Drupal CMS job package, or
# nothing: the job needs a composer.json with `name` and `type`.
_mdv_dcms_package_problem() {
  local root="$1" name type
  if [ ! -f "${root}/composer.json" ]; then
    printf "the module has no composer.json, which CI's Drupal CMS job needs ('test -f composer.json' fails)"
    return 0
  fi
  name="$(jq -r '.name // empty' "${root}/composer.json" 2>/dev/null)"
  type="$(jq -r '.type // empty' "${root}/composer.json" 2>/dev/null)"
  if [ -z "${name}" ] || [ -z "${type}" ]; then
    printf "the module's composer.json has no %s, which CI's Drupal CMS job needs" \
      "$( [ -n "${name}" ] || printf 'name'; [ -n "${name}${type}" ] || printf ' or '; [ -n "${type}" ] || printf 'type')"
  fi
}

# Print the module's top-level entries `mv ./*` would move: those of a clone
# (see _mdv_project_files) less dotfiles and _MDV_ROOT_SKIP.
_mdv_dcms_package_files() {
  local e
  while IFS= read -r e; do
    case "${e}" in "" | .*) continue ;; esac
    case " ${_MDV_ROOT_SKIP[*]} " in *" ${e} "*) continue ;; esac
    printf '%s\n' "${e}"
  done < <(_mdv_project_files "$1")
}

# The COMPOSER_* CI variables the job sees, as sorted NAME=value lines (not
# COMPOSER_HOME / COMPOSER_AUTH, which are local).
_mdv_dcms_composer_vars() {
  _mdv_composer_vars drupal-cms
}

# Print, for the build's header, which drupal_cms file CI's job would take
# its steps from (after ddev_module_developer_ci_versions_dcms), e.g.
# "CI's job would source drupal_cms 2.3.0's ci/site-templates-ci-test.sh
# (CMS_STABLE ~2.0; downloaded)".
_mdv_dcms_source_line() {
  local ref="${DDEV_MODULE_DEVELOPER_DCMS_REF:-?}" status="${DDEV_MODULE_DEVELOPER_DCMS_STATUS:-unknown}"
  case "${DDEV_MODULE_DEVELOPER_DCMS_KIND}" in
    script)
      case "${ref}" in
        "~"*) printf "CI's job would source %s from the drupal_cms release %s resolves to (not resolved here; see the note)" \
                "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" "${DDEV_MODULE_DEVELOPER_DCMS_FROM}" ;;
        *) printf "CI's job would source drupal_cms %s's %s (%s; %s)" "${ref}" "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" \
             "${DDEV_MODULE_DEVELOPER_DCMS_FROM}" "${status}" ;;
      esac ;;
    include)
      printf "the templates include drupal_cms %s's site-templates.ci.yml (%s)" "${ref}" "${status}" ;;
    *) printf "CI's job steps: %s" "${status}" ;;
  esac
}

# Print the drupal-cms build's inputs for the module at <root> as a JSON
# object (see _mdv_inputs). The drupal_cms ref (DCMS_SOURCE) isn't one: the
# steps don't use it.
_mdv_dcms_inputs() {
  local root="$1" version
  version="$(ddev_module_developer_ci_versions_var drupal-cms SITE_TEMPLATE_VERSION)"
  jq -n -c \
    --arg source "${root#"${DDEV_APPROOT}"/}" \
    --arg composer_json "$(_mdv_sha "${root}/composer.json")" \
    --arg files "$(_mdv_dcms_package_files "${root}" | sha256sum | cut -d' ' -f1)" \
    --arg template "$(ddev_module_developer_ci_versions_var drupal-cms SITE_TEMPLATE)" \
    --arg template_version "${version:-@stable}" \
    --arg php "$(ddev_module_developer_ci_versions_var drupal-cms PHP_VERSION)" \
    --arg composer_vars "$(_mdv_dcms_composer_vars | sha256sum | cut -d' ' -f1)" \
    '$ARGS.named'
}

# Print why a drupal-cms build with <old> inputs is stale against <new>.
_mdv_dcms_stale_reasons() {
  jq -n -r --argjson old "$1" --argjson new "$2" '
    def show: if . == "" or . == null then "-" else . end;
    [
      (if $old.source != $new.source then "built from " + ($old.source | show) else empty end),
      (if $old.composer_json != $new.composer_json then "composer.json changed" else empty end),
      (if $old.files != $new.files then "the module'"'"'s top-level files changed" else empty end),
      (if $old.template != $new.template then "site template " + ($old.template | show) + " → " + ($new.template | show) else empty end),
      (if $old.template_version != $new.template_version then "site template version " + ($old.template_version | show) + " → " + ($new.template_version | show) else empty end),
      (if $old.php != $new.php then "PHP " + ($old.php | show) + " → " + ($new.php | show) else empty end),
      (if $old.composer_vars != $new.composer_vars then "COMPOSER_* variables changed" else empty end)
    ] | join("; ")'
}

# Print why the failed drupal-cms build at <dir> (of the module at <root>)
# is worth trying again: what changed in its inputs since the attempt, and
# its age past MODULE_DEVELOPER_DEV_BUILD_MAX_AGE; for a build that failed
# because drupal_cms had no ci/site-templates-ci-test.sh at DCMS_SOURCE, also
# a DCMS_SOURCE that resolves differently now (from the cache). Nothing when
# none, or when the build didn't fail in one of CI's steps.
#
# Usage: ddev_module_developer_dcms_failed_changes <root> <dir>
ddev_module_developer_dcms_failed_changes() {
  local root="$1" stamp="$2/.module-developer/stamp.json" inputs reasons age step old
  [ "$(jq -r '.status // ""' "${stamp}" 2>/dev/null)" = "failed" ] || return 0
  step="$(jq -r '.failed_step // ""' "${stamp}" 2>/dev/null)"
  case "${step}" in "" | preflight | interrupted) return 0 ;; esac
  inputs="$(jq -c '.inputs' "${stamp}" 2>/dev/null)"
  reasons="$(_mdv_dcms_stale_reasons "${inputs}" "$(_mdv_dcms_inputs "${root}")" 2>/dev/null)"
  if [ "${step}" = "curl ci/site-templates-ci-test.sh" ]; then
    old="$(jq -r '.drupal_cms_ref // ""' "${stamp}" 2>/dev/null)"
    ddev_module_developer_ci_versions_dcms 1 >/dev/null 2>&1 || true
    if [ -n "${DDEV_MODULE_DEVELOPER_DCMS_REF}" ] && [ "${DDEV_MODULE_DEVELOPER_DCMS_REF}" != "${old}" ]; then
      reasons="${reasons:+${reasons}; }DCMS_SOURCE ${old:--} → ${DDEV_MODULE_DEVELOPER_DCMS_REF}"
    fi
  fi
  age="$(_mdv_dev_age_reason <(jq '. + {built_at: .started_at}' "${stamp}" 2>/dev/null))"
  [ -z "${age}" ] || reasons="${reasons:+${reasons}; }${age}"
  printf '%s' "${reasons}"
}

# Composer for the drupal-cms build, from <dir>, with php${V} first on PATH.
_mdv_dcms_composer() {
  local dir="$1"
  shift
  (cd "${dir}" && env -u COMPOSER -u BASH_ENV "${MDV_ENV[@]}" PATH="${MDV_META}/bin:${PATH}" \
    "${MDV_PHP_BIN}" "${MDV_COMPOSER}" "$@")
}

# The build steps (see above), run in a subshell with output to the build
# log, as _mdv_build_steps. Writes installed_core, installed_template,
# extension and package_type to ${MDV_META}/result.
_mdv_dcms_build_steps() {
  local root="$1" pkg="${MDV_DIR}/package" proj="${MDV_DIR}/drupal" e name ext type template version tver installed
  set -o pipefail
  template="${MDV_ROW_TEMPLATE}"
  version="${MDV_ROW_TEMPLATE_VERSION}"
  mkdir -p "${MDV_META}/bin" && ln -sfn "$(command -v "${MDV_PHP_BIN}")" "${MDV_META}/bin/php" \
    || _mdv_fail "could not link php${MDV_ROW_PHP} as php"

  _mdv_step "Linking the module into the package directory (CI: mv ./* \$PACKAGE_DIR)"
  mkdir -p "${pkg}" || _mdv_fail "could not create ${pkg}"
  while IFS= read -r e; do
    ln -s "$(_mdv_relpath "${root}/${e}" "${pkg}")" "${pkg}/${e}" || _mdv_fail "could not link ${e}"
  done < <(_mdv_dcms_package_files "${root}")
  ls "${pkg}"

  _mdv_step "composer create-project drupal/recommended-project drupal --no-install"
  _mdv_dcms_composer "${MDV_DIR}" create-project drupal/recommended-project drupal --no-install \
    || _mdv_fail "composer create-project drupal/recommended-project failed"

  name="$(_mdv_dcms_composer "${proj}" config name --working-dir="${pkg}" 2>/dev/null | tail -n 1)"
  [ -n "${name}" ] || _mdv_fail "composer config name found no package name in the module's composer.json"
  ext="${name##*/}"
  type="$(_mdv_dcms_composer "${proj}" config type --working-dir="${pkg}" 2>/dev/null | tail -n 1)"
  [ -n "${type}" ] || _mdv_fail "composer config type found no package type in the module's composer.json"

  _mdv_step "composer repository add ${ext} path \$PACKAGE_DIR"
  _mdv_dcms_composer "${proj}" repository add "${ext}" path "${pkg}" \
    || _mdv_fail "composer repository add failed"

  _mdv_step "composer require --no-install ${name}:@dev ${template}:${version} drush/drush"
  _mdv_dcms_composer "${proj}" require --no-install "${name}:@dev" "${template}:${version}" drush/drush \
    || _mdv_fail "composer require failed: ${name}, ${template}:${version} and drush/drush can't be installed together (see the log)"
  _mdv_step "composer remove --no-update drupal/core-recipe-unpack"
  _mdv_dcms_composer "${proj}" remove --no-update drupal/core-recipe-unpack \
    || _mdv_fail "composer remove drupal/core-recipe-unpack failed"
  _mdv_step "composer install"
  _mdv_dcms_composer "${proj}" install || _mdv_fail "composer install failed (see the log)"

  tver="$(_mdv_dcms_composer "${proj}" show "${template}" --format=json 2>/dev/null | jq -r '.versions[0] // empty')"
  echo "${template} version ${tver}"
  installed="$("${MDV_PHP_BIN}" -r 'include $argv[1]; echo \Drupal::VERSION;' "${proj}/vendor/autoload.php" 2>/dev/null | tail -n 1)"
  echo "Drupal core ${installed}"

  # Each run starts from web/sites/default as it is now.
  rm -rf "${MDV_META}/sites-default"
  cp -a "${proj}/web/sites/default" "${MDV_META}/sites-default" \
    || _mdv_fail "could not keep a copy of web/sites/default"
  printf 'installed_core=%s\ninstalled_template=%s\nextension=%s\npackage_type=%s\n' \
    "${installed}" "${tver}" "${ext}" "${type}" >> "${MDV_META}/result"
}

# Record a successful drupal-cms build (from ddev_module_developer_variant_build,
# which holds the lock), with <note> from the drupal_cms file check. The
# stamp records the drupal_cms ref, file and sha256 checked (not inputs).
_mdv_dcms_built() {
  local note="$1" installed template ext type
  installed="$(sed -n 's/^installed_core=//p' "${MDV_META}/result")"
  template="$(sed -n 's/^installed_template=//p' "${MDV_META}/result")"
  ext="$(sed -n 's/^extension=//p' "${MDV_META}/result")"
  type="$(sed -n 's/^package_type=//p' "${MDV_META}/result")"
  _mdv_write_stamp "${MDV_DIR}" built "$(jq -n --arg i "${installed}" --arg t "${template}" --arg e "${ext}" \
    --arg y "${type}" --arg r "${DDEV_MODULE_DEVELOPER_DCMS_REF}" --arg s "${DDEV_MODULE_DEVELOPER_DCMS_SHA}" \
    --arg f "${DDEV_MODULE_DEVELOPER_DCMS_FILE}" --arg from "${DDEV_MODULE_DEVELOPER_DCMS_FROM}" \
    --arg p "$(command -v "${MDV_PHP_BIN}")" --argjson now "$(date +%s)" \
    '{installed_core: $i, installed_template: $t, extension: $e, package_type: $y,
      drupal_cms_ref: $r, drupal_cms_file: $f, drupal_cms_from: $from, site_templates_sha: $s,
      php_binary: $p, built_at: $now}')"
  _mdv_cleanup
  echo ""
  echo "Built drupal-cms for ${MDV_PROJECT_NAME}: ${MDV_ROW_TEMPLATE} ${template}, Drupal ${installed}, PHP ${MDV_ROW_PHP}."
  [ -z "${note}" ] || echo "Note: ${note}"
  echo "Run CI's checks on it with 'ddev variants run drupal-cms'."
}

# --- run --------------------------------------------------------------------

_MDV_DCMS_SERVER=""     # the server's process group (drush serve)
_MDV_DCMS_WATCHDOG=""   # kills it when the run is SIGKILLed
_MDV_DCMS_RUN_FD=""

# Stop the server and the watchdog; release the run lock.
_mdv_dcms_run_cleanup() {
  local i
  if [ -n "${_MDV_DCMS_WATCHDOG}" ]; then
    kill "${_MDV_DCMS_WATCHDOG}" 2>/dev/null
    wait "${_MDV_DCMS_WATCHDOG}" 2>/dev/null
    _MDV_DCMS_WATCHDOG=""
  fi
  if [ -n "${_MDV_DCMS_SERVER}" ]; then
    kill -TERM -- "-${_MDV_DCMS_SERVER}" 2>/dev/null
    for i in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 -- "-${_MDV_DCMS_SERVER}" 2>/dev/null || break
      sleep 0.2
    done
    kill -KILL -- "-${_MDV_DCMS_SERVER}" 2>/dev/null
    wait "${_MDV_DCMS_SERVER}" 2>/dev/null
    _MDV_DCMS_SERVER=""
  fi
  if [ -n "${_MDV_DCMS_RUN_FD}" ]; then
    exec {_MDV_DCMS_RUN_FD}>&-
    _MDV_DCMS_RUN_FD=""
  fi
}

# Start `drush serve 127.0.0.1:<port>` in its own process group, from the
# Drupal project, on a random port in 20000-29999 (retried when it's taken),
# and wait until it answers (30s at most). Sets _MDV_DCMS_PORT. Returns 1
# when it doesn't come up. Its output goes to <log>.
_mdv_dcms_serve() {
  local log="$1" tries port i code
  for tries in 1 2 3 4 5 6 7 8 9 10; do
    port=$(( 20000 + RANDOM % 10000 ))
    # Someone else's server on the port would answer for ours.
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${port}/" 2>/dev/null)"
    [ "${code}" = "000" ] || continue
    # A background job of a non-interactive shell is in this shell's process
    # group, so setsid makes it a group leader without forking: $! is the
    # group to kill.
    setsid "${MDV_PHP_BIN}" "${MDV_COMPOSER}" exec drush -- serve "127.0.0.1:${port}" >> "${log}" 2>&1 < /dev/null &
    _MDV_DCMS_SERVER=$!
    # When this shell is killed outright no trap runs; the watchdog then
    # stops the server (a pdeathsig wouldn't reach drush's php -S child).
    ( trap - INT TERM; while kill -0 "$$" 2>/dev/null; do sleep 1; done; kill -TERM -- "-${_MDV_DCMS_SERVER}" 2>/dev/null ) &
    _MDV_DCMS_WATCHDOG=$!
    for i in $(seq 1 60); do
      if ! kill -0 "${_MDV_DCMS_SERVER}" 2>/dev/null; then
        break
      fi
      code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${port}/" 2>/dev/null)"
      if [ "${code}" != "000" ]; then
        _MDV_DCMS_PORT="${port}"
        return 0
      fi
      sleep 0.5
    done
    if kill -0 "${_MDV_DCMS_SERVER}" 2>/dev/null; then
      _mdv_dcms_run_cleanup_server
      echo "drush serve didn't answer on port ${port} within 30s; its output is in ${log}." >&2
      return 1
    fi
    _mdv_dcms_run_cleanup_server
    # Exited at once: most likely the port was taken. Try another, unless
    # it says something else.
    grep -qiE 'address already in use|failed to listen' "${log}" 2>/dev/null || break
  done
  echo "drush serve didn't start; its output is in ${log}:" >&2
  tail -n 20 "${log}" | sed 's/^/  | /' >&2
  return 1
}

# Stop the server and its watchdog, keeping the run lock.
_mdv_dcms_run_cleanup_server() {
  local fd="${_MDV_DCMS_RUN_FD}"
  _MDV_DCMS_RUN_FD=""
  _mdv_dcms_run_cleanup
  _MDV_DCMS_RUN_FD="${fd}"
}

# Run CI's Drupal CMS job's checks against the drupal-cms build of the module
# at <root> (after ddev_module_developer_ci_versions_load for its
# .gitlab-ci.yml and ddev_module_developer_variants_project): install the
# site template on SQLite on a fresh web/sites/default, install the module,
# serve the site and visit PAGES. Exits with 0 when every page answered and
# 1 otherwise; a missing, failed or running build is refused (exit 1), a
# stale one used after a warning. Never builds. Exits; doesn't return.
#
# Usage: ddev_module_developer_dcms_run <root>
ddev_module_developer_dcms_run() {
  local root="$1" dir meta proj php template ext type pages_raw page code fd rc reason
  local -a pages=() composer_env=()
  dir="$(ddev_module_developer_variant_dir drupal-cms)"
  meta="${dir}/.module-developer"
  proj="${dir}/drupal"
  ddev_module_developer_variant_status "${root}" drupal-cms
  case "${MDV_STATUS}" in
    fresh) ;;
    stale)
      echo "Warning: the drupal-cms build of ${MDV_PROJECT_NAME} is stale (${MDV_REASON}). Results may differ from CI; rebuild it with 'ddev variants build drupal-cms'." >&2
      ;;
    not-built)
      echo "drupal-cms isn't built for ${MDV_PROJECT_NAME}. Run 'ddev variants build drupal-cms' first." >&2
      exit 1
      ;;
    building)
      echo "The drupal-cms build of ${MDV_PROJECT_NAME} is being built right now. Run this again when 'ddev variants build drupal-cms' has finished." >&2
      exit 1
      ;;
    *)
      reason="${MDV_REASON:+ (${MDV_REASON})}"
      echo "The drupal-cms build of ${MDV_PROJECT_NAME} failed${reason}, so it can't be used. $(_mdv_failed_hint "${dir}" drupal-cms "${MDV_REASON}")" >&2
      exit 1
      ;;
  esac
  php="$(jq -r '.inputs.php // ""' "${meta}/stamp.json")"
  template="$(jq -r '.inputs.template // ""' "${meta}/stamp.json")"
  ext="$(jq -r '.extension // ""' "${meta}/stamp.json")"
  type="$(jq -r '.package_type // ""' "${meta}/stamp.json")"
  MDV_PHP_BIN="$(command -v "php${php}" 2>/dev/null)"
  if [ -z "${MDV_PHP_BIN}" ]; then
    echo "The drupal-cms build of ${MDV_PROJECT_NAME} needs PHP ${php:-?}, and php${php} isn't in the web container." >&2
    exit 1
  fi
  MDV_COMPOSER="$(command -v composer)"
  if [ -z "${MDV_COMPOSER}" ] || [ ! -d "${meta}/sites-default" ]; then
    echo "The drupal-cms build of ${MDV_PROJECT_NAME} is incomplete. Rebuild it with 'ddev variants build drupal-cms --force'." >&2
    exit 1
  fi

  # One run at a time on a build: each reinstalls its site.
  exec {fd}>"${meta}/run.lock" || exit 1
  _MDV_DCMS_RUN_FD="${fd}"
  if ! flock -n "${fd}"; then
    echo "Waiting for another drupal-cms run on this build to finish…" >&2
    flock "${fd}" || exit 1
  fi
  trap '_mdv_dcms_run_cleanup' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  # What the job's commands see: php${V} as php, the Drupal project's
  # vendor/bin, the build's COMPOSER_HOME and the job's COMPOSER_* variables.
  mapfile -t composer_env < <(_mdv_composer_env drupal-cms "${meta}/composer-home")
  for code in "${composer_env[@]}" COMPOSER_NO_INTERACTION=1; do
    export "${code?}"
  done
  ln -sfn "${MDV_PHP_BIN}" "${meta}/bin/php"
  export PATH="${meta}/bin:${proj}/vendor/bin:${PATH}"
  unset BASH_ENV COMPOSER
  cd "${proj}" || exit 1

  printf '==> Resetting web/sites/default to the build'"'"'s copy\n'
  chmod -R u+w web/sites/default 2>/dev/null
  rm -rf web/sites/default web/db.sqlite* db.sqlite*
  cp -a "${meta}/sites-default" web/sites/default || exit 1

  printf '\n==> drush site:install --db-url=sqlite://localhost/db.sqlite --yes ../recipes/%s\n' "${template##*/}"
  "${MDV_PHP_BIN}" "${MDV_COMPOSER}" exec drush -- site:install --db-url=sqlite://localhost/db.sqlite --yes "../recipes/${template##*/}" \
    || { echo "Installing Drupal with ${template} failed." >&2; exit 1; }

  case "${type}" in
    drupal-module)
      printf '\n==> drush pm:enable %s --yes\n' "${ext}"
      "${MDV_PHP_BIN}" "${MDV_COMPOSER}" exec drush -- pm:enable "${ext}" --yes ;;
    drupal-theme)
      printf '\n==> drush theme:install %s --yes\n' "${ext}"
      "${MDV_PHP_BIN}" "${MDV_COMPOSER}" exec drush -- theme:install "${ext}" --yes ;;
    drupal-recipe)
      printf '\n==> drush recipe ../recipes/%s\n' "${ext}"
      "${MDV_PHP_BIN}" "${MDV_COMPOSER}" exec drush -- recipe "../recipes/${ext}" ;;
    *)
      echo "Unsupported package type: ${type}"
      exit 1 ;;
  esac
  rc=$?
  [ "${rc}" -eq 0 ] || { echo "Installing ${ext} (${type}) failed." >&2; exit 1; }

  printf '\n==> drush serve (CI: port 8888)\n'
  : > "${meta}/drush-serve.log"
  _mdv_dcms_serve "${meta}/drush-serve.log" || exit 1
  echo "Serving on http://127.0.0.1:${_MDV_DCMS_PORT} (log: ${meta}/drush-serve.log)"

  # PAGES as the job sees it, split on whitespace as the job's unquoted
  # ${PAGES:-"/" "/user/login"} is.
  pages_raw="$(ddev_module_developer_ci_versions_var drupal-cms PAGES)"
  if [ -n "${pages_raw}" ]; then
    read -r -a pages <<< "${pages_raw}"
  else
    pages=("/" "/user/login")
  fi
  for page in "${pages[@]}"; do
    code="$(curl --silent --output /dev/null --location --fail -w '%{http_code}' "http://127.0.0.1:${_MDV_DCMS_PORT}${page}")" \
      || { echo "Failed to visit ${page} (HTTP ${code:-000})"; exit 1; }
    echo "Visited ${page} (HTTP ${code})"
  done
  exit 0
}
