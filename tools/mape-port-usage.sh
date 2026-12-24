#!/bin/sh
# mape-port-usage.sh
#
# MAP-E で割り当てられたポートのうち、現在何個が使用中かを表示します。
# ニチバン問題対策 map.sh（numgen inc による全ポート分散）で作られる
# nftables テーブルから割り当てポート一覧を読み、conntrack の記録と
# 突き合わせて数えます。
#
# 使い方:
#   sh mape-port-usage.sh [テーブル名]
#   テーブル名の既定値は mape_mape（インターフェース名が mape の場合）。
#   インターフェース名が違う場合は mape_<インターフェース名> を渡してください。
#
# 注意:
#   ポートはプロトコル（TCP/UDP/ICMP）ごとに別々に割り当てられるため、
#   使用数はプロトコル別に表示します。conntrack に残っている
#   TIME_WAIT 等の終了直後の接続も「使用中」に含まれます。

TABLE_NAME="${1:-mape_mape}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# nftables テーブルから SNAT ルールを1本取り出す
RULE_LINE="$(nft list table inet "$TABLE_NAME" 2>/dev/null | grep 'numgen inc mod' | head -n 1)"
if [ -z "$RULE_LINE" ]; then
    echo "テーブル inet $TABLE_NAME に numgen ルールが見つかりません" >&2
    echo "テーブル名を確認してください: nft list tables | grep mape" >&2
    exit 1
fi

# 共有IPv4アドレスと割り当てポート一覧を取り出す
SHARED_IP="$(echo "$RULE_LINE" | sed -n 's/.*snat ip to \([0-9.]*\):.*/\1/p')"
echo "$RULE_LINE" \
    | sed 's/.*map { //; s/ }.*//' \
    | tr ',' '\n' \
    | sed 's/.*: *//' \
    | sort -n -u > "$WORK_DIR/allocated.txt"
TOTAL_PORTS="$(wc -l < "$WORK_DIR/allocated.txt" | tr -d ' ')"

# conntrack から、返信側の宛先ポート（= 割り当てポート）を
# プロトコル付きで取り出す
awk -v shared_ip="$SHARED_IP" '
    $1 == "ipv4" {
        protocol = $3
        for (i = 1; i <= NF; i++) {
            if ($i == "dst=" shared_ip) {
                # この後ろにある最初の dport が割り当てポート
                for (j = i + 1; j <= NF; j++) {
                    if ($j ~ /^dport=/) {
                        sub(/^dport=/, "", $j)
                        print protocol, $j
                        break
                    }
                }
                break
            }
        }
    }
' /proc/net/nf_conntrack | sort -u > "$WORK_DIR/used.txt"

echo "共有IPv4アドレス: $SHARED_IP"
echo "割り当てポート数: $TOTAL_PORTS 個（プロトコルごと）"
for protocol in tcp udp icmp; do
    grep "^$protocol " "$WORK_DIR/used.txt" | cut -d' ' -f2 > "$WORK_DIR/used-$protocol.txt"
    used_count="$(grep -c -x -F -f "$WORK_DIR/allocated.txt" "$WORK_DIR/used-$protocol.txt")"
    echo "$protocol: $used_count / $TOTAL_PORTS 使用中"
done
