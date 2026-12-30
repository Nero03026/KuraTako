import Foundation

// MARK: - 依專案自動切換 PHP / Node.js 版本（zsh hook）

enum RuntimeAutoSwitchStatus: Equatable, Sendable {
    case unknown
    /// Hook script is written and `~/.zshrc` loads it.
    case active
    /// The block was installed before and has since been deleted from `~/.zshrc`; we don't put it back uninvited.
    case removedByUser
    case failed(String)
}

/// Writes the zsh hook that switches PHP / Node.js per project and registers it in `~/.zshrc` exactly once.
/// The hook itself is plain zsh so it keeps working while KuraTako is closed.
enum RuntimeAutoSwitch {
    static let beginMarker = "# >>> KuraTako runtime auto-switch >>>"
    static let endMarker = "# <<< KuraTako runtime auto-switch <<<"
    /// Fixed location under the home directory (independent of `customDataDirectory`) so the `~/.zshrc` line never goes stale.
    static let scriptRelativePath = "Library/Application Support/DBDock/shell/auto-switch.zsh"

    static var zshrcBlock: String {
        let path = "\"$HOME/\(scriptRelativePath)\""
        return [beginMarker,
                "# 依專案自動切換 PHP / Node.js 版本（由 KuraTako 加入；刪除這一段即可停用）",
                "[ -r \(path) ] && source \(path)",
                endMarker].joined(separator: "\n") + "\n"
    }

    static func scriptURL(home: URL) -> URL { home.appendingPathComponent(scriptRelativePath) }
    private static func installedFlagURL(home: URL) -> URL { scriptURL(home: home).deletingLastPathComponent().appendingPathComponent("zshrc-installed") }

    /// Text to append to an existing `~/.zshrc`, or nil when the block is already there. Existing content is never rewritten.
    static func zshrcAppendix(forExisting content: String) -> String? {
        guard !content.contains(beginMarker) else { return nil }
        return (content.isEmpty || content.hasSuffix("\n") ? "" : "\n") + (content.isEmpty ? "" : "\n") + zshrcBlock
    }

    /// Idempotent. `force` re-adds the block even if the user deleted it earlier.
    static func install(home: URL = FileManager.default.homeDirectoryForCurrentUser, force: Bool = false) -> RuntimeAutoSwitchStatus {
        let fm = FileManager.default
        do {
            let scriptURL = scriptURL(home: home)
            try fm.createDirectory(at: scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? String(contentsOf: scriptURL, encoding: .utf8)) != script {
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            }

            // Follow a symlinked ~/.zshrc (dotfiles repos) instead of replacing the link.
            let zshrc = home.appendingPathComponent(".zshrc").resolvingSymlinksInPath()
            let flag = installedFlagURL(home: home)
            var existing = ""
            if fm.fileExists(atPath: zshrc.path) {
                guard let text = try? String(contentsOf: zshrc, encoding: .utf8) else {
                    return .failed("無法讀取 ~/.zshrc（非 UTF-8 編碼），未寫入自動切換設定。")
                }
                existing = text
            }
            guard let appendix = zshrcAppendix(forExisting: existing) else {
                if !fm.fileExists(atPath: flag.path) { try Data().write(to: flag) }
                return .active
            }
            if fm.fileExists(atPath: flag.path) && !force { return .removedByUser }
            if fm.fileExists(atPath: zshrc.path) {
                let handle = try FileHandle(forWritingTo: zshrc)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(appendix.utf8))
            } else {
                try appendix.write(to: zshrc, atomically: true, encoding: .utf8)
            }
            try Data().write(to: flag)
            return .active
        } catch {
            return .failed("無法設定依專案自動切換：\(error.localizedDescription)")
        }
    }

    /// The hook. Project files are untrusted input: the script only pattern-matches and compares numbers, it never evaluates them.
    static let script = ##"""
# KuraTako：依專案自動切換 PHP / Node.js 版本
# 本檔由 KuraTako 自動產生，每次啟動 App 都會覆寫，請勿手動修改。
# 停用方式：在 ~/.zshrc 載入本檔之前加上 `export KURATAKO_AUTO_SWITCH=0`。
#
# 版本來源（由目前目錄往上層尋找，同一層依序採用第一個有指定版本的檔案）：
#   Node.js：.nvmrc → .node-version → package.json 的 engines.node
#   PHP：    .php-version → composer.json 的 config.platform.php → require.php
# 專案檔案內容一律視為不可信輸入：只做字元檢查與數字比較，不會被當成指令執行。

[[ -n ${ZSH_VERSION-} ]] || return 0
[[ ${KURATAKO_AUTO_SWITCH-} == 0 ]] && return 0

typeset -gA _kuratako_dir _kuratako_note

# 將「[v]A[.B[.C]]」解析成 reply=(A B C 已指定的數字段數)；x、X、* 視為萬用字元。
_kuratako_parse_version() {
  emulate -L zsh; setopt extendedglob
  local s=$1 p
  local -a parts nums
  local -i n=0 wild=0
  reply=()
  s=${s#[vV]}; s=${s%%[-+@]*}
  [[ -n $s && ${#s} -le 32 ]] || return 1
  parts=("${(@s:.:)s}")
  (( ${#parts} <= 4 )) || return 1
  for p in "${(@)parts[1,3]}"; do
    if [[ $p == (x|X|\*) ]]; then
      wild=1
    elif [[ $p == [0-9](#c1,4) ]] && (( ! wild )); then
      nums+=($(( 10#$p ))); (( n++ ))
    else
      return 1
    fi
  done
  reply=(${nums[1]:-0} ${nums[2]:-0} ${nums[3]:-0} $n)
}

# 版本條件的單一比較式（例如 >=20、^8.2、~8.3.0、20.x）。$1 為已編碼的版本數值。
_kuratako_match_token() {
  emulate -L zsh
  local -i v=$1 a b c n lo=0 hi=-1 negate=0
  local tok=$2 flavor=$3 op ver
  case $tok in
    ('>='*) op='>='; ver=${tok#??} ;;
    ('<='*) op='<='; ver=${tok#??} ;;
    ('!='*) op='='; negate=1; ver=${tok#??} ;;
    ('=='*) op='='; ver=${tok#??} ;;
    ('~>'*) op='~'; ver=${tok#??} ;;
    ('>'*) op='>'; ver=${tok#?} ;;
    ('<'*) op='<'; ver=${tok#?} ;;
    ('='*) op='='; ver=${tok#?} ;;
    ('^'*) op='^'; ver=${tok#?} ;;
    ('~'*) op='~'; ver=${tok#?} ;;
    (*) op='='; ver=$tok ;;
  esac
  _kuratako_parse_version "$ver" || return 1
  a=${reply[1]} b=${reply[2]} c=${reply[3]} n=${reply[4]}
  local -i exact=$(( a * 100000000 + b * 10000 + c ))
  local -i nextMajor=$(( (a + 1) * 100000000 )) nextMinor=$(( a * 100000000 + (b + 1) * 10000 ))
  case $op in
    ('=')
      case $n in
        (0) ;;
        (1) lo=$exact hi=$nextMajor ;;
        (2) lo=$exact hi=$nextMinor ;;
        (*) lo=$exact hi=$(( exact + 1 )) ;;
      esac ;;
    ('^')
      if (( n > 0 )); then
        lo=$exact
        if (( a > 0 || n == 1 )); then hi=$nextMajor
        elif (( b > 0 || n == 2 )); then hi=$nextMinor
        else hi=$(( exact + 1 )); fi
      fi ;;
    ('~')
      if (( n > 0 )); then
        lo=$exact
        if (( n == 1 )); then hi=$nextMajor
        elif (( n == 2 )) && [[ $flavor == composer ]]; then hi=$nextMajor
        else hi=$nextMinor; fi
      fi ;;
    ('>=') lo=$exact ;;
    ('>')
      case $n in
        (0) return 1 ;;
        (1) lo=$nextMajor ;;
        (2) lo=$nextMinor ;;
        (*) lo=$(( exact + 1 )) ;;
      esac ;;
    ('<')
      (( n > 0 )) || return 1
      hi=$exact ;;
    ('<=')
      case $n in
        (0) ;;
        (1) hi=$nextMajor ;;
        (2) hi=$nextMinor ;;
        (*) hi=$(( exact + 1 )) ;;
      esac ;;
  esac
  if (( v >= lo && (hi < 0 || v < hi) )); then
    return $negate
  fi
  return $(( ! negate ))
}

# 版本條件（npm / Composer 語法）：以 || 或 | 分隔的任一組成立即可，組內需全部成立。
_kuratako_in_range() {
  emulate -L zsh; setopt extendedglob
  local -i v=$1 i ok
  local range=$2 flavor=$3 alt
  local -a words
  range=${range//\|\|/\|}
  for alt in "${(@s:|:)range}"; do
    alt=${alt//,/ }
    alt=${alt//(#b)([\<\>=\^\~\!])[[:space:]]##/${match[1]}}
    words=(${=alt})
    (( ${#words} )) || continue
    ok=1 i=1
    while (( i <= ${#words} )); do
      if [[ ${words[i+1]-} == - && -n ${words[i+2]-} ]]; then
        _kuratako_match_token $v ">=${words[i]}" $flavor && _kuratako_match_token $v "<=${words[i+2]}" $flavor || { ok=0; break }
        (( i += 3 ))
      else
        _kuratako_match_token $v "${words[i]}" $flavor || { ok=0; break }
        (( i += 1 ))
      fi
    done
    (( ok )) && return 0
  done
  return 1
}

# 列出已安裝的 Homebrew 版本：_kc_num（編碼後的版本）、_kc_ver、_kc_dir（opt 路徑）。
_kuratako_candidates() {
  emulate -L zsh; setopt extendedglob
  local name=$1 root d real ver
  local -A seen
  _kc_num=() _kc_ver=() _kc_dir=()
  for root in "${(@s.:.)${KURATAKO_OPT_ROOTS:-/opt/homebrew/opt:/usr/local/opt}}"; do
    [[ -d $root ]] || continue
    for d in $root/$name(N) $root/$name@*(N); do
      [[ -x $d/bin/$name ]] || continue
      real=${d:A}
      [[ -n ${seen[$real]-} ]] && continue
      seen[$real]=1
      ver=${${real:t}%%_*}
      _kuratako_parse_version "$ver" || continue
      (( reply[4] > 0 )) || continue
      _kc_num+=($(( reply[1] * 100000000 + reply[2] * 10000 + reply[3] )))
      _kc_ver+=("${reply[1]}.${reply[2]}.${reply[3]}")
      _kc_dir+=($d)
    done
  done
}

# 讀取版本檔第一個有內容的行（略過空行與 # 註解）。
_kuratako_read_rc() {
  emulate -L zsh; setopt extendedglob
  local line
  local -i count=0
  REPLY=
  [[ -f $1 && -r $1 ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    (( ++count > 20 )) && break
    line=${line%%\#*}
    line=${line//$'\r'/}
    line=${${line##[[:space:]]##}%%[[:space:]]##}
    [[ -n $line ]] && { REPLY=$line; return 0 }
  done < $1
  return 1
}

# 從 JSON 文字取出 "<section>": { ... "<key>": "<值>" ... }；不執行任何內容。
_kuratako_json_value() {
  emulate -L zsh
  local file=$1 section=$2 key=$3 content
  local -a match mbegin mend
  local MATCH MBEGIN MEND
  REPLY=
  [[ -f $file && -r $file ]] || return 1
  content=$(<$file) || return 1
  (( ${#content} <= 2097152 )) || return 1
  if [[ $content =~ "\"$section\"[[:space:]]*:[[:space:]]*\\{[^}]*\"$key\"[[:space:]]*:[[:space:]]*\"([^\"]*)\"" ]]; then
    REPLY=${match[1]}
    [[ -n $REPLY ]] && return 0
  fi
  return 1
}

# 由目前目錄往上找版本指定：設定 _ks_spec、_ks_src（檔案路徑）、_ks_kind（rc / range）。
_kuratako_find_spec() {
  emulate -L zsh
  local kind=$1 dir=$PWD f
  _ks_spec= _ks_src= _ks_kind=
  while true; do
    if [[ $kind == node ]]; then
      for f in .nvmrc .node-version; do
        if _kuratako_read_rc $dir/$f; then _ks_spec=$REPLY _ks_src=$dir/$f _ks_kind=rc; return 0; fi
      done
      if _kuratako_json_value $dir/package.json engines node; then
        _ks_spec=$REPLY _ks_src=$dir/package.json _ks_kind=range; return 0
      fi
    else
      if _kuratako_read_rc $dir/.php-version; then _ks_spec=$REPLY _ks_src=$dir/.php-version _ks_kind=rc; return 0; fi
      if _kuratako_json_value $dir/composer.json platform php; then
        _ks_spec=$REPLY _ks_src=$dir/composer.json _ks_kind=platform; return 0
      fi
      if _kuratako_json_value $dir/composer.json require php; then
        _ks_spec=$REPLY _ks_src=$dir/composer.json _ks_kind=range; return 0
      fi
    fi
    [[ $dir == / || -z $dir ]] && break
    dir=${dir:h}
  done
  return 1
}

# 依版本指定挑出符合條件的最高已安裝版本：設定 _kr_dir、_kr_ver、_kr_exact（0 表示與指定版本不完全相同）。
# 回傳 1：沒有符合的已安裝版本；回傳 2：無法解析版本指定。
_kuratako_resolve() {
  emulate -L zsh; setopt extendedglob
  local kind=$1 spec=$2 speckind=$3 range flavor=npm lower
  local -i i best=0 evenOnly=0 want=0
  local -a _kc_num _kc_ver _kc_dir
  _kr_dir= _kr_ver= _kr_exact=1
  [[ $kind == php ]] && flavor=composer
  [[ ${#spec} -le 64 && $spec == [[:alnum:]\ .\<\>=\^\~\*\|,/@_+!-]## ]] || return 2
  range=$spec
  if [[ $speckind != range ]]; then
    lower=${(L)spec}
    if [[ $kind == node && $lower == (node|stable|latest|current) ]]; then
      range='*'
    elif [[ $kind == node && $lower == 'lts/*' ]]; then
      range='*' evenOnly=1
    elif [[ $kind == node && $lower == lts/* ]]; then
      case ${lower#lts/} in
        (argon) range=4 ;; (boron) range=6 ;; (carbon) range=8 ;; (dubnium) range=10 ;;
        (erbium) range=12 ;; (fermium) range=14 ;; (gallium) range=16 ;; (hydrogen) range=18 ;;
        (iron) range=20 ;; (jod) range=22 ;; (krypton) range=24 ;;
        (*) return 2 ;;
      esac
    elif _kuratako_parse_version "${spec#php@}" && (( reply[4] > 0 )); then
      # Homebrew 的 Node.js 以主版本、PHP 以「主.次」版本提供，指定到修補版本時放寬比對。
      if [[ $kind == php && ${reply[4]} -ge 2 ]]; then
        range="${reply[1]}.${reply[2]}"
      else
        range="${reply[1]}"
      fi
      [[ $speckind == rc ]] && (( reply[4] == 3 )) && want=$(( reply[1] * 100000000 + reply[2] * 10000 + reply[3] ))
    fi
  fi
  # 先確認條件本身看得懂：每個比較式都必須能解析。
  _kuratako_validate_range "$range" || return 2
  _kuratako_candidates $kind
  for (( i = 1; i <= ${#_kc_num}; i++ )); do
    (( evenOnly && (_kc_num[i] / 100000000) % 2 )) && continue
    _kuratako_in_range ${_kc_num[i]} "$range" $flavor || continue
    if (( best == 0 || _kc_num[i] > _kc_num[best] )); then best=$i; fi
  done
  (( best )) || return 1
  _kr_dir=${_kc_dir[best]} _kr_ver=${_kc_ver[best]}
  (( want && want != _kc_num[best] )) && _kr_exact=0
  return 0
}

# 檢查版本條件裡的每個比較式都能解析（避免把看不懂的內容當成「尚未安裝」）。
_kuratako_validate_range() {
  emulate -L zsh; setopt extendedglob
  local range=$1 alt w
  local -a words
  local -i any=0
  range=${range//\|\|/\|}
  for alt in "${(@s:|:)range}"; do
    alt=${alt//,/ }
    alt=${alt//(#b)([\<\>=\^\~\!])[[:space:]]##/${match[1]}}
    words=(${=alt})
    for w in $words; do
      [[ $w == - ]] && continue
      w=${w##(\>=|\<=|\!=|==|\~\>|\>|\<|=|\^|\~)}
      _kuratako_parse_version "$w" || return 1
      any=1
    done
  done
  (( any ))
}

_kuratako_apply() {
  emulate -L zsh
  local kind=$1 label=$2 cur=${_kuratako_dir[$1]-} new= note=
  local _ks_spec _ks_src _ks_kind _kr_dir _kr_ver _kr_exact
  if _kuratako_find_spec $kind; then
    _kuratako_resolve $kind "$_ks_spec" $_ks_kind
    case $? in
      (0)
        new=$_kr_dir/bin
        (( _kr_exact )) || note="KuraTako：${_ks_src:t} 指定 $label $_ks_spec，改用已安裝的 $_kr_ver。" ;;
      (1) note="KuraTako：${_ks_src:t} 需要 $label $_ks_spec，但尚未安裝符合的版本，改用系統預設版本。可在 KuraTako 版本管理中心安裝。" ;;
      (*) note="KuraTako：無法解析 ${_ks_src:t} 指定的 $label 版本，改用系統預設版本。" ;;
    esac
  fi
  if [[ $new != $cur ]]; then
    [[ -n $cur ]] && path=("${(@)path:#${(b)cur}}")
    [[ -n $new ]] && path=($new "${(@)path}")
    _kuratako_dir[$kind]=$new
  fi
  if [[ -n $note && $note != ${_kuratako_note[$kind]-} ]]; then
    print -r -u2 -- $note
  fi
  _kuratako_note[$kind]=$note
}

_kuratako_auto_switch() {
  [[ ${KURATAKO_AUTO_SWITCH-} == 0 ]] && return 0
  _kuratako_apply node Node.js
  _kuratako_apply php PHP
  return 0
}

autoload -Uz add-zsh-hook
add-zsh-hook chpwd _kuratako_auto_switch
_kuratako_auto_switch
"""##
}
