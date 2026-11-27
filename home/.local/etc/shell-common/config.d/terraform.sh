# shellcheck shell=bash

# Shared provider plugin cache for Terraform and OpenTofu: each provider is
# downloaded once and symlinked into every project's .terraform instead of
# being copied per project. An exported TF_PLUGIN_CACHE_DIR wins. Same default
# path as tofu-modules-ecomm-env's common-shell-env.sh, so both share one cache.
_tf_plugin_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/terraform/plugin-cache"

if [[ -z "${TF_PLUGIN_CACHE_DIR:-}" ]]; then
  export TF_PLUGIN_CACHE_DIR="$_tf_plugin_cache_dir"

  [[ -d "$TF_PLUGIN_CACHE_DIR" ]] \
    || mkdir -p "$TF_PLUGIN_CACHE_DIR"
fi

unset _tf_plugin_cache_dir

# vim: filetype=bash
