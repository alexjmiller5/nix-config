# postRun hook for a backup job: copy every file under a folder into soma's
# archive with that job's own token. `soma files put` never overwrites and
# checks the stored bytes, so a rerun after a failure is safe.
#   removeLocal: drop each local file once stored (snapshots nobody reads here).
#   Otherwise uploaded names are kept in <dir>.uploaded so they go up once.
#   loader = { url; tokenCommand; }: once every file is stored, call the endpoint that
#   loads them into tables. A failed load fails the job.
{
  pkgs,
  username,
  hubUrl,
}:
{
  name,
  dir,
  prefix,
  tokenCommand,
  removeLocal ? false,
  loader ? null,
}:
toString (
  pkgs.writeShellScript "${name}-soma-upload" ''
    set -euo pipefail
    dir=''${1:-${pkgs.lib.escapeShellArg dir}}
    export SOMA_HUB_URL=${pkgs.lib.escapeShellArg hubUrl}
    SOMA_HUB_TOKEN="$(${pkgs.lib.escapeShellArgs tokenCommand})"
    export SOMA_HUB_TOKEN
    soma=''${SOMA_BIN:-/etc/profiles/per-user/${username}/bin/soma}
    uploaded="$dir.uploaded"
    /usr/bin/touch "$uploaded"
    cd "$dir"
    failed=0
    while IFS= read -r file; do
      file=''${file#./}
      /usr/bin/grep -Fxq -- "$file" "$uploaded" && continue
      # The second key covers a rerun on the same day, whose snapshot has other bytes.
      sum=$(/usr/bin/shasum -a 256 -- "$file" | /usr/bin/cut -c1-8)
      if "$soma" files put ${pkgs.lib.escapeShellArg prefix}"$file" "$file" >/dev/null </dev/null ||
        "$soma" files put ${pkgs.lib.escapeShellArg prefix}"$file.$sum" "$file" >/dev/null </dev/null; then
        echo "stored ${prefix}$file"
        ${if removeLocal then ''/bin/rm -f -- "$file"'' else ''printf '%s\n' "$file" >> "$uploaded"''}
      else
        echo "ERROR: could not store $file"
        failed=1
      fi
    done < <(/usr/bin/find . -type f ! -name .DS_Store | /usr/bin/sort)
    ${pkgs.lib.optionalString removeLocal ''/usr/bin/find . -mindepth 1 -type d -empty -delete; /bin/rm -f "$uploaded"''}
    ${pkgs.lib.optionalString (loader != null) ''
      if [ "$failed" = 0 ]; then
        # The token goes in on stdin, never in the arguments. A long load answers with redirects.
        token="$(${pkgs.lib.escapeShellArgs loader.tokenCommand})"
        printf 'header = "Authorization: Bearer %s"\n' "$token" |
          /usr/bin/curl --disable --config - --fail --silent --show-error --location --data "" \
            --proto '=https' --max-time 900 ${pkgs.lib.escapeShellArg loader.url} || failed=1
        echo
      fi
    ''}
    exit "$failed"
  ''
)
