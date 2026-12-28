#!/usr/bin/env bash
# tools/license-lint.sh — 授權契約(hand-off-rust-iteration2 §1–§2):repo 根有 Apache-2.0 的
# LICENSE(自有程式碼),每個 vendored 來源與 vendored crate 在 vendor/LICENSES.tsv 恰有一列
# 人工確認過的授權。
#
#   tools/license-lint.sh               # 檢查本樹(audit A7 呼叫;rc 0 = 過)
#   tools/license-lint.sh --selftest    # 正控 1 + 負控 7(每個壞形先斷言存在,再斷言必紅)
#   tools/license-lint.sh --root <dir>  # 對另一份樹檢查(selftest 用)
#   tools/license-lint.sh --generate > vendor/LICENSES.tsv  # 重產登記表(離線純解析,勿觸網)
#
# 契約:
#   L1 雙向:MANIFEST 每個 name(suite,或 submodule 列第 2 欄的 modules/modules/<X>)在
#      LICENSES.tsv 恰一列;registry-* 內每個 vendored crate name(以 Cargo.toml 的 name 欄為準)
#      恰「每種授權一列」—— 同名各版本同授權 → 一列(note 記版本),同名不同授權 → 各一列;
#      反之每列都對應一個真實來源或 crate,不可多列
#   L2 spdx 欄非空、單一 SPDX 風格運算式(= Cargo.toml 的 license 字串,僅正規化空白;
#      crate 列的 spdx 必須與樹內 Cargo.toml 一致,改授權必重產)
#   L3 evidence:來源列 = 授權檔相對其來源樹根(suite→vendor/src/rusteda;modules/modules/<X>→
#      vendor/src/rusteda/modules/<X>);crate 列 = 該 crate 任一 vendored 目錄內的授權檔名
#      (LICENSE*/COPYING*/UNLICENSE*);填 upstream(樹內無授權檔)必須附 note
#   L4 repo 根 LICENSE = Apache-2.0 本文(自有程式碼;第三方授權在 vendor/LICENSES.tsv 與各樹內)
# 純 bash 3.2 + BSD awk(無 <()、無 pipefail 假設、容器無 python 也能跑)。本檔不得觸網(鐵 1)。
set -u
cd "$(dirname "$0")/.." || exit 2

HDR=$(printf 'name\tspdx\tevidence\tnote')

# src_base <manifest-name> → 該來源樹根(相對 repo 根);空 = 無對應(hand-off §2 映射)
src_base() {
    case "$1" in
        suite)             echo "vendor/src/rusteda" ;;
        modules/modules/*) echo "vendor/src/rusteda/modules/${1#modules/modules/}" ;;
        *)                 echo "" ;;
    esac
}

# man_names <file> → 每行一個來源 name(submodule 列取第 2 欄;跳過 # 註解與空行)
man_names() {
    awk '$1 !~ /^#/ && NF { if ($1 == "submodule") print $2; else print $1 }' "$1"
}

# crate_index <root> <out> → 每行 dir<TAB>name<TAB>version<TAB>license<TAB>license-file
# (一次 awk 掃所有 vendored Cargo.toml;name/version 以 Cargo.toml 為準,含版本後綴目錄)
crate_index() {
    local r="$1" o="$2"
    : > "$o"
    ls -d "$r"/vendor/registry-* >/dev/null 2>&1 || return 0
    find "$r"/vendor/registry-* -maxdepth 2 -name Cargo.toml -exec awk -F'"' '
        function norm(s) { gsub(/[ \t\r\n]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
        function flush() { if (n != "") printf "%s\t%s\t%s\t%s\t%s\n", d, n, v, sp, lf }
        FNR == 1 { flush(); d = FILENAME; sub(/\/Cargo\.toml$/, "", d); n = ""; v = ""; sp = ""; lf = "" }
        /^name = "/ && n == "" { n = $2 }
        /^version = "/ && v == "" { v = $2 }
        /^license = "/ && sp == "" { sp = norm($2) }
        /^license-file = "/ && sp == "" { lf = $2; sp = "LicenseRef-" $2; sub(/.*\//, "", sp) }
        END { flush() }
    ' {} + >> "$o" 2>/dev/null
}

# crate_files <root> <out> → 每行 dir<TAB>filename(crate 目錄內的授權類檔案;NOTICE 不算)
crate_files() {
    local r="$1" o="$2"
    : > "$o"
    ls -d "$r"/vendor/registry-* >/dev/null 2>&1 || return 0
    find "$r"/vendor/registry-* -maxdepth 2 -type f \
        \( -iname 'LICENSE*' -o -iname 'COPYING*' -o -iname 'UNLICENSE*' -o -iname 'LICENCE*' \) -print 2>/dev/null \
      | awk '{ f = $0; sub(/.*\//, "", f); sub(/\/[^\/]*$/, ""); printf "%s\t%s\n", $0, f }' >> "$o"
}

check() { # check <root> — 結果印到 stdout,rc 0/1
    local root="$1" man lic idx fls raw out fails n_src n_rows n_crates skip tag name ev base crc
    man="$root/vendor/MANIFEST.txt"; lic="$root/vendor/LICENSES.tsv"
    if [ ! -f "$man" ]; then echo "[L] FAIL — 缺 $man"; return 1; fi
    if [ ! -f "$lic" ]; then echo "[L] FAIL — 缺 ${lic}(vendor/LICENSES.tsv)"; return 1; fi
    idx=$(mktemp "${TMPDIR:-/tmp}/licidx.XXXXXX"); fls=$(mktemp "${TMPDIR:-/tmp}/licfls.XXXXXX")
    raw=$(mktemp "${TMPDIR:-/tmp}/licraw.XXXXXX"); out=$(mktemp "${TMPDIR:-/tmp}/licchk.XXXXXX")
    : > "$out"; : > "$raw"
    [ "$(grep -v '^#' "$lic" | head -n 1)" = "$HDR" ] || echo "FAIL: LICENSES.tsv 表頭必為 name/spdx/evidence/note(tab 分欄;# 註解行可放最前)" >> "$out"
    crate_index "$root" "$idx"; crate_files "$root" "$fls"
    awk -F'\t' -v T_IDX="$idx" -v T_FLS="$fls" -v T_MAN="$man" -v T_LIC="$lic" -v HDRV="$HDR" '
        FILENAME == T_IDX {
            d2n[$1] = $2; crates[$2] = 1
            k = $2 SUBSEP $4
            if (!(k in nlic)) { nlic[k] = 1; nld[$2] = nld[$2] + 1 }
            next
        }
        FILENAME == T_FLS {
            n = d2n[$1]
            if (n != "") { k = n SUBSEP $2; fls[k] = 1 }
            next
        }
        FILENAME == T_MAN {
            if ($0 ~ /^#/ || $0 !~ /[^ \t\r]/) next
            ms = split($0, mf, /[ \t]+/)
            if (ms >= 2 && mf[1] == "submodule") n = mf[2]; else n = mf[1]
            if (n != "") src[n] = 1
            next
        }
        FILENAME == T_LIC {
            if ($0 == HDRV) next   # 表頭行(# 註解可出現在任何位置)
            if ($1 == "" || $1 ~ /^#/) next
            name = $1; spdx = $2; ev = $3; note = $4
            rcount[name] = rcount[name] + 1
            if (!(name in src) && !(name in crates)) { printf "FAIL: L1 LICENSES.tsv 列 %s 不對應任何 MANIFEST 來源或 vendored crate\n", name; next }
            if (spdx == "") { printf "FAIL: L2 %s 的 spdx 欄為空\n", name; next }
            if (spdx ~ /[\t;"\\]/) { printf "FAIL: L2 %s 的 spdx 欄含不該出現的字元(tab/引號/分號):%s\n", name, spdx; next }
            if (name in crates) {
                rlic[name SUBSEP spdx] = 1
                k = name SUBSEP spdx
                if (!(k in nlic)) { printf "FAIL: L2 %s 的 spdx 與 vendored Cargo.toml 不符:%s(重跑 tools/license-lint.sh --generate)\n", name, spdx; next }
            }
            if (ev == "upstream") {
                if (note == "") printf "FAIL: L3 %s evidence=upstream 必須附 note(為何 tree 內無授權檔)\n", name
            } else if (ev == "" || ev ~ /^\// || ev ~ /\.\./) {
                printf "FAIL: L3 %s 的 evidence 欄為空或非相對路徑:%s\n", name, ev
            } else if (name in src) {
                printf "SRCEV\t%s\t%s\n", name, ev
            } else {
                k = name SUBSEP ev
                if (!(k in fls)) printf "FAIL: L3 %s 的 evidence 檔不在任何 vendored 目錄:registry-*/<%s>/%s\n", name, name, ev
            }
        }
        END {
            for (n in src) {
                c = (n in rcount) ? rcount[n] : 0
                if (c != 1) printf "FAIL: L1 MANIFEST 來源 %s 在 LICENSES.tsv 有 %d 列(必為 1)\n", n, c
            }
            for (n in crates) {
                c = (n in rcount) ? rcount[n] : 0
                d = nld[n]
                if (c != d) printf "FAIL: L1 crate %s 在 LICENSES.tsv 有 %d 列(樹內 %d 種授權 → 必為 %d)\n", n, c, d, d
                for (k in nlic) {
                    split(k, kp, SUBSEP)
                    kk = kp[1] SUBSEP kp[2]
                    if (kp[1] == n && !(kk in rlic)) printf "FAIL: L2 crate %s 的授權 %s 沒有對應列\n", n, kp[2]
                }
            }
        }
    ' "$idx" "$fls" "$man" "$lic" >> "$raw"
    grep '^FAIL:' "$raw" >> "$out" || true
    # L3 來源列:evidence 相對其來源樹根(hand-off §2 映射);樹未 checkout → SKIP 計數
    skip=0
    while IFS=$'\t' read -r tag name ev; do
        [ "$tag" = "SRCEV" ] || continue
        base=$(src_base "$name")
        if [ -z "$base" ]; then echo "FAIL: L3 $name 無來源樹映射(suite→vendor/src/rusteda;modules/modules/<X>→vendor/src/rusteda/modules/<X>)" >> "$out"; continue; fi
        if [ ! -d "$root/$base" ]; then skip=$((skip+1)); continue; fi
        [ -f "$root/$base/$ev" ] || echo "FAIL: L3 $name 的 evidence 檔不存在:$base/$ev" >> "$out"
    done < "$raw"
    # L4
    if [ ! -f "$root/LICENSE" ]; then
        echo "FAIL: L4 repo 根缺 LICENSE(自有程式碼 = Apache-2.0)" >> "$out"
    elif ! grep -q '^ *Apache License' "$root/LICENSE" || ! grep -q 'Version 2.0, January 2004' "$root/LICENSE" \
         || ! grep -q 'WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND' "$root/LICENSE"; then
        echo "FAIL: L4 LICENSE 不是 Apache-2.0 本文(自有程式碼的授權)" >> "$out"
    fi
    fails=$(grep -c '^FAIL:' "$out" || true)
    n_src=$(man_names "$man" | wc -l | tr -d ' ')
    n_rows=$(awk -F'\t' -v HDRV="$HDR" '$0 != HDRV && $1 != "" && $1 !~ /^#/ { c++ } END { print c + 0 }' "$lic")
    n_crates=$(awk -F'\t' '{ print $2 }' "$idx" | sort -u | wc -l | tr -d ' ')
    rm -f "$idx" "$fls" "$raw"
    if [ "$fails" -eq 0 ]; then
        local sk=""
        [ "$skip" -gt 0 ] && sk="(${skip} 個來源樹未 checkout → SKIP)"
        echo "[L] PASS — 授權契約:L1 雙向(來源 ${n_src} 恰一列;crate ${n_crates} 名 ↔ ${n_rows} 列)、L2 spdx、L3 evidence${sk}、L4 LICENSE Apache-2.0"
        rm -f "$out"
        return 0
    fi
    echo "[L] FAIL — ${fails} 項問題;第一項:$(grep -m1 '^FAIL:' "$out" | sed 's/^FAIL: //')"
    grep '^FAIL:' "$out"
    rm -f "$out"
    return 1
}

# classify <file> — 授權依「檔案本文」分類(不憑記憶);認不出 → rc 1(人工補列)
classify() {
    local f="$1"
    if grep -q 'Apache License' "$f" && grep -q 'Version 2.0, January 2004' "$f"; then echo "Apache-2.0"; return 0; fi
    if grep -qi 'LESSER GENERAL PUBLIC LICENSE' "$f"; then   # 先比 LESSER,免被檔內 GPLv3 本文騙
        if grep -qi 'any later version' "$f"; then echo "LGPL-3.0-or-later"; else echo "LGPL-2.1-only"; fi
        return 0
    fi
    if grep -q 'GNU GENERAL PUBLIC LICENSE' "$f"; then
        local v="" lat
        grep -q 'Version 3' "$f" && v="3.0"
        grep -q 'Version 2' "$f" && v="2.0"
        if grep -qi 'any later version' "$f"; then lat="-or-later"; else lat="-only"; fi
        if [ -n "$v" ]; then echo "GPL-${v}${lat}"; return 0; fi
    fi
    if grep -q 'Mozilla Public License Version 2.0' "$f"; then echo "MPL-2.0"; return 0; fi
    if grep -q 'Permission is hereby granted, free of charge' "$f"; then echo "MIT"; return 0; fi
    if grep -q 'Internet Systems Consortium' "$f" && grep -q 'Permission to use, copy, modify' "$f"; then echo "ISC"; return 0; fi
    if grep -q 'Redistributions of source code' "$f"; then
        if grep -q 'neither the name of' "$f"; then echo "BSD-3-Clause"; else echo "BSD-2-Clause"; fi
        return 0
    fi
    echo "license-lint: 無法從本文自動分類 $f — 請人工認定後手動補列" >&2
    return 1
}

selftest() { # 正控 1 + 負控 7;每個負控先斷言「壞形存在」再斷言「必紅」(沒有壞形就通過 = 假綠)
    local t chk tsv licp pass=0 fail=0 crc
    t=$(mktemp -d "${TMPDIR:-/tmp}/liclint.XXXXXX") || exit 2
    trap 'rm -rf "$t"' EXIT
    chk="$t/check.out"; tsv="$t/vendor/LICENSES.tsv"; licp="$t/LICENSE.pristine"
    mkdir -p "$t/vendor/src/rusteda/modules/RustDRC" "$t/vendor/registry-apps/libc" "$t/vendor/registry-apps/wincolor"
    printf 'name = "libc"\nversion = "0.2.174"\nlicense = "MIT OR Apache-2.0"\n' > "$t/vendor/registry-apps/libc/Cargo.toml"
    printf 'name = "wincolor"\nversion = "0.1.0"\nlicense = "MIT"\n' > "$t/vendor/registry-apps/wincolor/Cargo.toml"
    echo 'MIT License' > "$t/vendor/registry-apps/libc/LICENSE-MIT"
    printf 'Apache License\nVersion 2.0, January 2004\n' > "$t/vendor/src/rusteda/LICENSE"
    cp "$t/vendor/src/rusteda/LICENSE" "$t/vendor/src/rusteda/modules/RustDRC/LICENSE"
    cp LICENSE "$licp" || { echo "license-lint selftest: 無法讀 repo 根 LICENSE"; rm -rf "$t"; trap - EXIT; return 2; }
    {
        echo '# selftest manifest'
        echo 'suite https://github.com/lab-emi/RustEDA main (95662d04)'
        echo 'submodule modules/modules/RustDRC -deadbeef'
    } > "$t/vendor/MANIFEST.txt"
    {
        echo '# selftest tsv(練習 # 註解行)'
        printf 'name\tspdx\tevidence\tnote\n'
        printf 'suite\tApache-2.0\tLICENSE\t\n'
        printf 'modules/modules/RustDRC\tApache-2.0\tLICENSE\t\n'
        printf 'libc\tMIT OR Apache-2.0\tLICENSE-MIT\t\n'
        printf 'wincolor\tMIT\tupstream\tno license file in crate; SPDX from Cargo.toml\n'
    } > "$tsv"
    cp "$tsv" "$tsv.pristine"; cp "$licp" "$t/LICENSE"
    check "$t" > "$chk" 2>&1; crc=$?
    if [ "$crc" -eq 0 ] && grep -q '^\[L\] PASS' "$chk"; then echo "  正控(好樹必綠)           PASS"; pass=$((pass+1))
    else echo "  正控(好樹必綠)           FAIL"; fail=$((fail+1)); fi
    neg() { # neg <label> <期望訊息> <斷言壞形存在的指令…>
        local label="$1" expect="$2"; shift 2
        if ! "$@"; then echo "  負控(${label}) FAIL:壞形不存在"; fail=$((fail+1)); return; fi
        check "$t" > "$chk" 2>&1; crc=$?
        if [ "$crc" -eq 0 ]; then echo "  負控(${label}) FAIL:壞形竟綠"; fail=$((fail+1)); return; fi
        if ! grep -q -- "$expect" "$chk"; then echo "  負控(${label}) FAIL:期望訊息未出現(${expect})"; fail=$((fail+1)); return; fi
        echo "  負控(${label}) PASS(必紅)"; pass=$((pass+1))
    }
    # 1 刪一列(MANIFEST 來源無授權列)
    cp "$tsv.pristine" "$tsv"; grep -v $'^modules/modules/RustDRC\t' "$tsv.pristine" > "$tsv"
    neg "MANIFEST 來源缺列" "L1 MANIFEST 來源 modules/modules/RustDRC" test "$(grep -c $'^modules/modules/RustDRC\t' "$tsv")" -eq 0
    # 2 多一列(不對應任何來源/crate)
    cp "$tsv.pristine" "$tsv"; printf 'ghost\tMIT\tupstream\tx\n' >> "$tsv"
    neg "多出無來源的列" "L1 LICENSES.tsv 列 ghost" grep -q $'^ghost\tMIT\tupstream\tx$' "$tsv"
    # 3 spdx 空
    cp "$tsv.pristine" "$tsv"; awk -F'\t' 'BEGIN{OFS="\t"} $1=="libc"{$2=""} {print}' "$tsv.pristine" > "$tsv"
    neg "spdx 欄為空" "L2 libc 的 spdx 欄為空" grep -q $'^libc\t\tLICENSE-MIT' "$tsv"
    # 4 evidence 檔不存在
    cp "$tsv.pristine" "$tsv"; awk -F'\t' 'BEGIN{OFS="\t"} $1=="suite"{$3="COPYING"} {print}' "$tsv.pristine" > "$tsv"
    neg "evidence 檔不存在" "L3 suite 的 evidence 檔不存在" grep -q $'^suite\tApache-2.0\tCOPYING' "$tsv"
    # 5 upstream 無 note
    cp "$tsv.pristine" "$tsv"; awk -F'\t' 'BEGIN{OFS="\t"} $1=="wincolor"{$4=""} {print}' "$tsv.pristine" > "$tsv"
    neg "evidence=upstream 無 note" "L3 wincolor evidence=upstream 必須附 note" grep -q $'^wincolor\tMIT\tupstream\t$' "$tsv"
    # 6 LICENSE 不是 Apache 本文 / 7 缺 LICENSE
    cp "$licp" "$t/LICENSE"; echo "MIT License" > "$t/LICENSE"
    neg "LICENSE 非 Apache-2.0 本文" "L4 LICENSE 不是 Apache-2.0" grep -q 'MIT License' "$t/LICENSE"
    rm -f "$t/LICENSE"
    neg "repo 根缺 LICENSE" "L4 repo 根缺 LICENSE" test ! -e "$t/LICENSE"
    echo "license-lint selftest: $((pass+fail)) / $((pass+fail)) 項 — pass ${pass} / fail ${fail}(正控 1 + 負控 7)"
    rm -rf "$t"; trap - EXIT
    [ "$fail" -eq 0 ]
}

generate() { # 產生 vendor/LICENSES.tsv 到 stdout;摘要到 stderr;認不出授權 → rc 非 0(不憑記憶)
    local man="vendor/MANIFEST.txt" idx fls raw srct names name base f cand sp n_src genc
    local n_rows n_crates n_up
    [ -f "$man" ] || { echo "license-lint: 缺 $man" >&2; return 2; }
    idx=$(mktemp "${TMPDIR:-/tmp}/licidx.XXXXXX"); fls=$(mktemp "${TMPDIR:-/tmp}/licfls.XXXXXX")
    raw=$(mktemp "${TMPDIR:-/tmp}/licraw.XXXXXX"); srct=$(mktemp "${TMPDIR:-/tmp}/licsrc.XXXXXX")
    names=$(mktemp "${TMPDIR:-/tmp}/licnames.XXXXXX")
    genc=0; n_src=0
    crate_index . "$idx"; crate_files . "$fls"; man_names "$man" > "$names"
    while read -r name; do
        [ -z "${name:-}" ] && continue
        base=$(src_base "$name")
        if [ -z "$base" ] || [ ! -d "$base" ]; then echo "license-lint: 來源 $name 無映射或樹不存在($base)" >&2; genc=1; continue; fi
        f=""
        for cand in LICENSE LICENSE.md LICENSE.txt LICENCE LICENCE.md COPYING COPYING.md COPYING.LESSER COPYING.LESSERv3 UNLICENSE UNLICENSE.md; do
            [ -f "$base/$cand" ] && { f="$cand"; break; }
        done
        if [ -z "$f" ]; then
            for cand in $(ls "$base" 2>/dev/null | grep -iE '^(licen[cs]e|copying|unlicense)' | sort); do
                [ -f "$base/$cand" ] && { f="$cand"; break; }
            done
        fi
        if [ -z "$f" ]; then echo "license-lint: 來源 $name($base)樹內無授權檔 — 請人工補列" >&2; genc=1; continue; fi
        sp=$(classify "$base/$f") || { genc=1; continue; }
        printf '%s\t%s\t%s\t\n' "$name" "$sp" "$f" >> "$srct"
        n_src=$((n_src+1))
    done < "$names"
    awk -F'\t' -v F_IDX="$idx" -v F_FLS="$fls" -v ROWS="$raw" '
        function rank(f) {
            if (f == "LICENSE" || f == "LICENSE.md" || f == "LICENSE.txt" || f == "LICENCE" || f == "LICENCE.md") return 0
            if (f == "COPYING" || f == "COPYING.md" || f == "COPYING.txt") return 1
            if (f == "UNLICENSE" || f == "UNLICENSE.md" || f == "UNLICENSE.txt") return 2
            if (f ~ /^[Ll][Ii][Cc][Ee][Nn][Ss][Ee]?[-_.]/) return 3
            if (f ~ /^[Cc][Oo][Pp][Yy][Ii][Nn][Gg]/) return 4
            return 9
        }
        FILENAME == F_IDX {
            d2n[$1] = $2
            k = $2 SUBSEP $4
            if (!(k in seen)) seen[k] = 1
            vk = k SUBSEP $3
            if (!(vk in vseen) && $3 != "") { vseen[vk] = 1; vers[k] = (vers[k] == "" ? $3 : vers[k] "," $3) }
            if ($5 != "" && !((k SUBSEP "lf") in lfk)) { lfk[k SUBSEP "lf"] = 1; lfv[k] = $5 }
            next
        }
        FILENAME == F_FLS {
            n = d2n[$1]
            if (n == "") next
            r = rank($2)
            if (!(n in brank) || r < brank[n] || (r == brank[n] && $2 < bevi[n])) { brank[n] = r; bevi[n] = $2 }
            next
        }
        END {
            for (k in seen) {
                split(k, kp, SUBSEP)
                n = kp[1]; l = kp[2]
                ev = (n in bevi) ? bevi[n] : "upstream"
                note = ""
                if (ev == "upstream") note = ((n in lfv) ? "license-file = " lfv[n] "; not vendored" : "no license file in crate; SPDX from Cargo.toml")
                vs = vers[k]
                if (vs != "" && index(vs, ",") > 0) note = (note == "" ? "" : note "; ") "versions " vs
                printf "%s\t%s\t%s\t%s\n", n, l, ev, note >> ROWS
            }
        }
    ' "$idx" "$fls"
    echo '# vendor/LICENSES.tsv — 每個 vendored 來源 / crate 一列人工確認過的授權(name/spdx/evidence/note,tab 分欄)'
    echo '# 產生:tools/license-lint.sh --generate > vendor/LICENSES.tsv(離線純解析 MANIFEST.txt / Cargo.toml;勿手改,改了 lint 會紅)'
    printf 'name\tspdx\tevidence\tnote\n'
    cat "$srct"; sort -u -t "$(printf '\t')" -k1,1 -k2,2 "$raw"
    n_rows=$(grep -c . "$raw"); n_crates=$(awk -F'\t' '{ print $1 }' "$raw" | sort -u | wc -l | tr -d ' ')
    n_up=$(awk -F'\t' '$3 == "upstream" { c++ } END { print c + 0 }' "$raw")
    echo "license-lint --generate: 來源 ${n_src} 列 + crate ${n_rows} 列(${n_crates} 名;evidence=upstream ${n_up})— 人工確認後 commit" >&2
    rm -f "$idx" "$fls" "$raw" "$srct" "$names"
    return "$genc"
}

usage() { sed -n '2,/^set -u$/p' "$0" | sed '$d'; }

case "${1:-}" in
    --selftest) selftest ;;
    --root) shift; check "${1:?--root <dir>}" ;;
    --generate) generate ;;
    -h|--help) usage; exit 0 ;;
    "") check . ;;
    *) echo "license-lint: 未知參數 $1" >&2; usage >&2; exit 2 ;;
esac
