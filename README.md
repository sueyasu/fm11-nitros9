# Fujitsu FM-11用 NitrOS-9

[English version](README.md.en)

このリポジトリは、[NitrOS-9](https://github.com/nitros9project/nitros9) を Fujitsu FM-11 向けに移植したものです。

上流の NitrOS-9 ソースツリーをベースにした fork として管理しており、可能な限り FM-11 固有の実装を分離しながら、上流の変更を取り込める構成を維持しています。

## 現在の状況

FM-11 向け **NitrOS-9 Level 1 / Level 2** の移植は、いずれも基本実装を完了しています。

6809版とHD63C09版の双方について、2D / 2HDフロッピーおよびHDDからの起動と通常操作を確認しています。

### 共通ハードウェア／デバイス対応

Level 1 / Level 2 の共通デバイスとHDD対応数は次の通りです。

- Motorola 6809 / Hitachi HD63C09
- FM-11ローカルコンソール
- USART0シリアル端末（既定8N1・8251A ×16、送受信とも割り込み駆動。tmodeで通信条件・DIPクロック分周を変更可能）
- 5.25インチ 2D FDD（4台）
- 5.25インチ 2HD FDD（4台）
- 富士通製FM-11用HDD（Level 1: 1台、Level 2: 4台）


### Level 1

Level 1では、次の機能を実装しています。

- RBF / RBSuper
- Pipe
- ANSI / VT100端末制御
- `format`
- `cobbler`
- `os9gen`
- `more`
- MinTED / dEd
- 各種標準コマンド、ディスクユーティリティ

FM-11固有のLevel 1ソースは主に次にあります。

```text
level1/fm11/
```

### Level 2

Level 2では、FM-11の4 KiB MMRページを2枚ずつ組み合わせ、NitrOS-9 Level 2からは通常の8 KiB DATブロックとして扱う方式を採用しています。

現在の実装には次が含まれます。

- 4 KiB MMRページを用いた8 KiBペアMMU実装
- FM-11用kernel trampoline
- RBF / RBSuper
- Pipe / Shell pipeline
- ANSI / VT100端末制御
- `format`
- `cobbler`
- `os9gen`
- Level 2用メモリ／プロセス診断コマンド

FM-11固有のLevel 2ソースは主に次にあります。

```text
level2/fm11/
```

## ビルド環境

FM-11版のビルドには、主に次が必要です。

- [LWTOOLS](http://lwtools.projects.l-w.ca/) (`lwasm`)
- [ToolShed](https://github.com/n6il/toolshed) (`os9`)
- Python 3
- 標準的なUnixコマンドラインツール

Linux環境でのビルドを想定しています。

## ビルド方法

リポジトリをcloneします。

```sh
git clone https://github.com/sueyasu/fm11-nitros9.git
cd fm11-nitros9
```

FM-11用イメージ生成の共通入口は次です。

```sh
scripts/fm11/build-images.sh LEVEL CPU [MEDIA]
```

指定値は次の通りです。

```text
LEVEL : 1 | 2
CPU   : 6809 | 6309
MEDIA : 2d | 2hd | all
```

`MEDIA`を省略した場合は`all`です。

### Level 1

6809版の2D / 2HDイメージを作成する例:

```sh
scripts/fm11/build-images.sh 1 6809
```

6309版:

```sh
scripts/fm11/build-images.sh 1 6309
```

生成物:

```text
fm11-l1-6809-2d.rbf
fm11-l1-6809-2d.d88
fm11-l1-6809-2hd.rbf
fm11-l1-6809-2hd.d88

fm11-l1-6309-2d.rbf
fm11-l1-6309-2d.d88
fm11-l1-6309-2hd.rbf
fm11-l1-6309-2hd.d88
```

### Level 2

6809版:

```sh
scripts/fm11/build-images.sh 2 6809
```

6309版:

```sh
scripts/fm11/build-images.sh 2 6309
```

生成物:

```text
fm11-l2-6809-2d.rbf
fm11-l2-6809-2d.d88
fm11-l2-6809-2hd.rbf
fm11-l2-6809-2hd.d88

fm11-l2-6309-2d.rbf
fm11-l2-6309-2d.d88
fm11-l2-6309-2hd.rbf
fm11-l2-6309-2hd.d88
```

特定メディアだけを作成する場合は、例えば次のようにします。

```sh
scripts/fm11/build-images.sh 2 6809 2d
```

### ブランクHDDイメージ

HDDイメージはLevelやCPUに依存しません。指定したHDD機種と同じgeometryのブランクイメージを生成します。

```sh
scripts/fm11/make-hdd-image.sh m2233b
```

生成例:

```text
fm11-m2233b.img
```

この段階ではIPL、boot track、RBF filesystem、OSファイルは入っていません。FM-11エミュレータでHDD機種を設定してから接続し、NitrOS-9上で初期化します。


## 起動ドライブとデバイス名

物理デバイス名はLevel 1 / Level 2で共通です。

- `/MD0`～`/MD3`: 5.25インチ 2D
- `/ND0`～`/ND3`: 5.25インチ 2HD
- `/DD`: DIPスイッチで選択した起動ディスク
- `/H0`: HDD0（Level 1では1台のみ、Level 2ではH0～H3に対応）

ディスクイメージを目的の物理ドライブに装着し、エミュレータのDIPスイッチ設定で起動媒体と起動ドライブ番号（0～3）を選択してリセットします。例えば2HD FDD 2から起動する場合は、2HD FDDを有効にし、起動ドライブ番号を2にします。HDD起動はLevel 1では番号0、Level 2では0～3を指定できます。目的の媒体だけを有効にすると確実に選択できます。

起動後、`/DD` は実際の起動ディスクを指します。システムコマンドや設定ファイルは `/DD/CMDS` と `/DD/SYS` から参照できます。物理デバイス名は起動媒体によって変わりません。論理FDD名 `/D0`～`/D3` は提供しません。

RBSuperのスロットは両Level共通で、MD0/1=0/1、ND0/1=2/3、H0～H3=4～7、MD2/3=8/9、ND2/3=10/11です。Level 1では5～7を予約とします。

## 2HDフロッピーの物理フォーマット

2HDは全77シリンダ・両面とも26セクタ×256バイトのMFM形式です。
シリンダ0は起動専用で、面0にROM IPL、面1にBootp1を配置します。
RBFのLSN 0は従来どおりシリンダ1・面0・セクタ1で、容量は3952セクタ（988 KiB）です。
2DとHDDのフォーマットには変更ありません。

旧2HD（シリンダ0・面0のみ128バイトFM）とのRBFデータ互換性は維持されますが、
新しい `cobbler` / `os9gen` でIPLを書き込むには、対象媒体を新形式で物理フォーマットしてください。
`format -l` による論理フォーマットだけでは旧物理形式は変わりません。
データを退避してから物理FORMATし、起動ディスクを再作成してください。

## HDD構成と利用方法

HDDのデバイス名はLevel 1では `/H0`、Level 2では `/H0`～`/H3` です。
標準の2D・2HD起動イメージには両LevelともM2233B用 `/H0` を常駐させます。Level 2のHDD起動イメージでは、起動先の機種に合ったディスクリプタを使用し、起動時に物理HDD番号に対応する `/Hn` に変更します。FM-11エミュレータで現在サポートしているHDD機種に合わせてdescriptorとbootlistを用意しています。

対応機種:

```text
M2230B  315 cylinders x  2 heads
M2231B  157 cylinders x  4 heads
M2232B  157 cylinders x  6 heads
M2233B  315 cylinders x  4 heads
M2234B  315 cylinders x  6 heads
M2235B  315 cylinders x  8 heads
M2241B  747 cylinders x  4 heads
M2242B  747 cylinders x  7 heads
M2243B  747 cylinders x 11 heads
```

すべて32 sectors/track、256 bytes/sectorです。既定のHDD profileはM2233Bです。

例えばM2233Bを利用する場合、ホスト側でブランクイメージを生成します。

```sh
scripts/fm11/make-hdd-image.sh m2233b
```

エミュレータでこのイメージをM2233Bとして接続し、Level 1またはLevel 2のシステムFDDから起動します。NitrOS-9上では、まずHDDを初期化します。

```text
format /h0
```

Level 2で別のHDDを使用する場合は、実際の装置番号と機種に合ったディスクリプタをロードします。例えばHDD2がM2233Bの場合:

```text
load /dd/sys/modules/h2_m2233b_fm11
format /h2
```

標準FDDのH0はM2233B専用です。HDD0に別機種を接続する場合は、その機種に合ったH0ディスクリプタを含むOS9Bootを用意してください。HDD起動時には起動ディスクの機種に合ったディスクリプタが常駐します。

現在起動中のシステム構成を基にbootable HDDを作る場合は `cobbler` を利用できます。

```text
cobbler /h0
```

bootlistを明示してOS9Bootを生成する場合は `os9gen` を利用します。M2233Bの例:

```text
os9gen /h0 < /DD/SYS/BOOTLISTS/bootlist.hd.m2233b
```

ほかのHDD機種では末尾の機種名を変更します。`bootlist.hd` は既定のM2233B profileです。

起動ディスクにはコマンドとシステムファイルも必要です。例えばLevel 2のHDD2を初期化した後、次のように実行します（コピー先は空の状態にしてください）。

```text
cobbler /h2
makdir /h2/CMDS
makdir /h2/SYS
chd /dd/CMDS
dsave /h2/CMDS ! shell -p
chd /dd/SYS
dsave /h2/SYS ! shell -p
chd /dd
```

コピー完了後、DIPスイッチでHDDと装置番号2を選択し、リセットすると `/DD` と `/H2` がその起動HDDを指します。HDD0やFDDの起動ディスク化も、対象の物理デバイス名を指定して同様に行えます。IPLとBootp1は `cobbler` / `os9gen` が `/DD/SYS/IPL` と `/DD/SYS/BOOT` から読み込みます。


## `/DD/SYS` の構成

FM-11版では、Level 1 / Level 2で `/DD/SYS` 配下の配置規約を共通化しています。

代表的な構成:

```text
/DD/SYS/IPL/
    IPL.2D
    IPL.2HD
    IPL.HD

/DD/SYS/BOOT/
    Bootp1.2D
    Bootp1.2HD
    Bootp1.HD

/DD/SYS/MODULES/
    ... bootfile生成用モジュール ...

/DD/SYS/BOOTLISTS/
    bootlist.2d
    bootlist.2hd
    bootlist.hd
    bootlist.hd.m2230b
    ...
    bootlist.hd.m2243b
```

`cobbler` と `os9gen` は、これらのファイルを `/DD/SYS` から読み込みます。

配置規約は共通ですが、Level 1とLevel 2ではIPL、Bootp1、各モジュールの内容が異なる場合があります。特にLevel 2のBootp1はREL / Boot / Krnを含むLevel 2専用kernel trackです。

## FM-11用ブート構成

FM-11では通常のRBF領域とは別に、FDDのcylinder 0をブート用に使用します。

Level 2では、IPLからREL / Boot / Krnを含むkernel trackをロードし、その後OS9Bootを読み込んでシステムを起動します。

`format`、`cobbler`、`os9gen` はFM-11固有のIPL / boot track配置に対応しています。

## ソースツリー

主なFM-11固有ファイル:

```text
defs/fm11.d
level1/fm11/
level2/fm11/
scripts/fm11/
```

### Level 1

```text
level1/fm11/
    bootlists/   boot module list
    cmds/        FM-11固有コマンド、移植コマンド、診断ツール
    ipl/         FM-11 IPL
    modules/     driver、descriptor、boot、console等
    sys/         FM-11固有システムファイル
```

### Level 2

```text
level2/fm11/
    bootlists/   Level 2 boot module list
    ipl/         Level 2用FM-11 IPL
    kernel/      FM-11固有kernel関連コード
    modules/     MMU、boot、driver、descriptor等
```

共通化が適切な上流ソースは直接利用し、大幅なFM-11固有変更はできるだけ `level1/fm11/` または `level2/fm11/` に分離しています。

## Level 2 MMUモデル

NitrOS-9 Level 2は8 KiB単位のDATを前提としていますが、FM-11のMMRは4 KiB単位です。

FM-11版では、連続する2つの4 KiB物理ページを1つの8 KiB論理ブロックとして扱います。

```text
OS-9 block 0 -> FM-11 MMR slot 0,1
OS-9 block 1 -> FM-11 MMR slot 2,3
OS-9 block 2 -> FM-11 MMR slot 4,5
...
OS-9 block 7 -> FM-11 MMR slot E,F
```

これにより、NitrOS-9 Level 2本来の8 KiBメモリ管理をできるだけ維持しつつ、FM-11のMMRに対応しています。

## 既知の注意点

- FM-11エミュレータによっては、HD63C09命令実装に差があります。6309版の動作検証には対応済みのエミュレータを使用してください。

## Upstream

本リポジトリはNitrOS-9 projectをベースにしています。

[NitrOS-9 Project](https://github.com/nitros9project/nitros9)

上流の変更を取り込みながら、FM-11固有実装を本リポジトリで維持します。

## License

本リポジトリは、上流NitrOS-9ソースのライセンス条件を継承します。

個々のファイルに追加のcopyright／license記述がある場合は、それぞれのソースファイルおよび上流projectの記述を参照してください。

### Level 2 カーネルのアセンブルリスト

イメージのビルド後、次のコマンドでリスティングのみ生成できます。

```sh
scripts/fm11/build-listings.sh 6809
```

CPU は `6809`、`6309`、`all` を指定できます。HDD イメージのビルド後は
第2引数に `hdd` を指定します（省略時は `floppy`）。出力先は
`level2/fm11/build-core-<CPU>/` の `krn.lst`、`krnp2.lst`、`ioman.lst` です。
再アセンブルしたバイナリが既存ビルドと一致することを検証し、既存のバイナリや
イメージは変更しません。元のビルドと同じソースおよびバージョン設定を使用してください。
