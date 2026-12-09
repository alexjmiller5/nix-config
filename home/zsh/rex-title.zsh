[[ -n ${REX_BLOCK:-} ]] || return 0
autoload -Uz add-zsh-hook

_rex_command_precmd() {
  printf '%s' "${_rex_last_shell_command:-}" | rex-tab-title shell
}

_rex_command_preexec() {
  local -a words
  words=(${(z)1})
  case ${words[1]:t} in
    codex|cdx)
      local resume_id=
      if [[ ${words[2]:-} == resume ]]; then
        resume_id=${words[3]:-}
      fi
      rex-tab-title agent "$resume_id"
      ;;
    claude|pi)
      rex-tab-title agent
      ;;
    *)
      _rex_last_shell_command=$1
      printf '%s' "$_rex_last_shell_command" | rex-tab-title shell
      ;;
  esac
}

add-zsh-hook preexec _rex_command_preexec
add-zsh-hook precmd _rex_command_precmd
