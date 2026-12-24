# OpenWrt MAP-E ニチバン対策 map.sh

日本の MAP-E（IPoE）で、割り当てられた送信元ポートを全部使い切れるようにする
`/lib/netifd/proto/map.sh` の置き換え版です。

## なぜ必要か

日本の MAP-E では、1契約に割り当てられるポートが複数の飛び飛びの範囲
（ポートセット）に分かれています。OpenWrt 標準の `map.sh` は範囲ごとに
SNAT ルールを作りますが、実際には最初の範囲に接続が集中してしまい、
ポートが早く枯渇して通信が詰まることがあります（いわゆるニチバン問題）。

## 元になったもの

- OpenWrt 標準 `package/network/ipv6/map/files/map.sh`
  （2020年から変更されておらず、25.12 ブランチでも同じ内容です）
- cmspam 氏の修正版（fakemanhk/openwrt-jp-ipoe の `map.sh.new`）

cmspam 版の修正内容は次のとおりです。

1. 割り当てポートを全部列挙する（`DONT_SNAT_TO` に書いたポートは除外）
2. 専用の nftables テーブルを作る
3. `numgen inc` で、接続ごとに使う送信元ポートを全範囲へ順番に振り分ける
4. 標準の SNAT 実装（範囲ごとのルール）はコメントアウトする

## このリポジトリでの追加修正（2026-12-23）

SNAT の動作自体は cmspam 版から変えず、次の3点だけ直しました。

1. **テーブル名をインターフェースごとに分けた**
   旧: 全インターフェース共通の `inet mape` テーブルを、セットアップのたびに
   削除して作り直していたため、MAP-E インターフェースが複数あると
   後から起動した方が先のルールを消してしまいました。
   新: `mape_<インターフェース名>` という名前で分け、自分のテーブルだけを
   張り替えます。
2. **後片付けを追加した**
   旧: インターフェースを落としてもテーブルが残り続けました。
   新: `proto_map_teardown()` で自分のテーブルを削除します。
3. **ポート除外判定を軽くした**
   旧: ポート1つごとに `grep` を起動していたため、割り当てポート数分
   （国内MAP-Eでは240〜1008個程度）のプロセス起動が走っていました。
   新: シェルの `case` パターンで判定し、外部コマンドを起動しません。
   あわせて未使用変数 `counter` を削除しました。

既知の割り切り（直していません）:

- 送信元ポートは順番に割り当てられるため、ランダム性は弱くなります。
  MAP-E の共有 IP では実害は小さいと判断しています。
- ポート列挙のため、起動時の処理は標準版より重くなります。

## 設置方法

ルーター上で実行します。事前に現在のファイルを退避してください。
GitHub から直接取得する場合は次のとおりです。

```sh
cp /lib/netifd/proto/map.sh /root/map.sh.bak
wget -O /lib/netifd/proto/map.sh https://raw.githubusercontent.com/masamasa1029/OpenWrt-MAPE-map-sh/main/map.sh
chmod +x /lib/netifd/proto/map.sh
```

旧版（cmspam 版）からの入れ替えでは、旧テーブル `inet mape` が残ります。
再起動すれば消えますが、その場で消す場合は次を実行してください。

```sh
nft delete table inet mape
```

反映は MAP-E インターフェースの再起動か、ルーターの再起動で行います。

```sh
ifdown wan6 && ifup wan6   # インターフェース名は環境に合わせる
```

## sysupgrade で消えないようにする

手で置いたファイルは、Attended Sysupgrade / owut でもそのままでは
引き継がれません。保持対象に登録してください。

```sh
grep -qx '/lib/netifd/proto/map.sh' /etc/sysupgrade.conf || \
  echo '/lib/netifd/proto/map.sh' >> /etc/sysupgrade.conf
sysupgrade -l | grep map.sh
```

新しいイメージには標準版が入っていますが、保持されたこのファイルが
overlay 側に復元されて上書き（シャドウ）します。

## 確認方法

```sh
# テーブルとルールができているか
nft list tables | grep mape
nft list table inet mape_wan6   # 名前はインターフェース名に合わせる

# 通信できるか
ping -c 3 8.8.8.8
```

## 使用中ポート数の確認

`tools/mape-port-usage.sh` で、割り当てポートのうち現在何個が
使用中かを確認できます（プロトコル別に表示）。

```sh
wget -O /tmp/mape-port-usage.sh https://raw.githubusercontent.com/masamasa1029/OpenWrt-MAPE-map-sh/main/tools/mape-port-usage.sh
sh /tmp/mape-port-usage.sh            # mape で始まるテーブルを自動検出
sh /tmp/mape-port-usage.sh mape_wan6  # テーブルを指定する場合
```

## サーバー公開ポートを除外したい場合

`map.sh` 冒頭の `DONT_SNAT_TO` に、SNAT に使わせたくないポートを
空白区切りで書いてください（範囲指定は不可）。

```sh
DONT_SNAT_TO="0 2938 7088"
```

## ライセンス

元ファイルと同じ GPL-2.0 です。ファイル冒頭の著作権表示と
cmspam 氏の修正コメントはそのまま残しています。
