# Ambeo Companion

[English](README.md) | [日本語](README.ja.md)

Sennheiser AMBEO Soundbar Mini (Plus / Max は 未検証) を macOS 上から快適に操作・連携するためのメニューバー・アプリケーションです。

macOS の eARC / HDMI パススルー環境における音量調整の制約を解消し、キーボードのメディアキー連携、Dolby Atmos 音量自動補正、無音放置時の自動スリープ（Eco Standby）からの強制覚醒、OSD 表示、グローバルショートカット機能などを提供します。

---

## 主な機能（機能概略）

- **メディアキー連動・音量同期**:
  - Apple Magic Keyboard や Mac の音量キー（音量アップ、音量ダウン、消音）をインターセプトし、eARC 経由では操作できない AMBEO サウンドバーの本体音量とリアルタイムに同期します。
- **macOS ネイティブ風 HUD / OSD (On-Screen Display)**:
  - 音量変更や各種モード切替時に、macOS 標準のボリュームインジケータに似た HUD を画面上に表示します。
  - 実機リモコン、本体ボタン、Web UI など外部からの操作もロングポーリングによりリアルタイム検知し、OSD に即座に反映します。
  - AMBEO 名の横にレベルを表示します。下段の Atmos、ナイト、ボイス、エコのバッジは、オフのときは白枠、オンのときは色付きで表示します。
  - マルチディスプレイ環境でもアクティブな画面にスムーズに追従し、滑らかなフェードアニメーションを実現しています。
- **Atmos Boost (Dolby Atmos 自動音量補正)**:
  - Dolby Atmos（空間オーディオ）とステレオ PCM 音源が混在するプレイリスト再生時、音源切り替えに伴う音量差を自動で解消するため、Atmos 再生時に指定した音量（0〜40%）を自動でブーストします。
  - サウンドバーがミュート中の間はブーストを適用しません（AMBEO は音量書き込みで自動的にミュート解除されるため）。ミュートを解除した瞬間に適用されます。
- **Stealth Rewind (Experimental)**:
  - Apple Music (`Music.app`) 再生中、ステレオ PCM と Dolby Atmos などの物理フォーマット切替に伴う HDMI/eARC 再ネゴシエーション中に曲の冒頭が欠ける（頭切れする）問題を解消します。
  - フォーマット切替を検知すると即座に AMBEO を Mute し、サウンドバー側の入力フォーマットロックを検出した時点で `Music.app` の再生位置を `0:00` へ自動巻き戻し、設定した待機時間（`Stealth Rewind Delay`、デフォルト 250 ms）でシーク前のバッファ吐き出しを待ってから Mute を解除します（5 秒の安全タイムアウトは遷移開始時点で武装されるため Mute 要求自体の遅延にも適用され、Mute / Mute 解除の HTTP 要求はそれぞれ 2 秒上限。万が一フォーマット通知が来ない場合でも必ず Mute 解除します）。
- **Fallback Audio Format 制御**:
  - Dolby Atmos 非再生時に macOS が 192 kHz にデフォルト化して不要な処理負荷や遅延が生じるのを防ぎ、指定したフォーマット（48 kHz 2ch など）へ自動フォールバックします。
- **Auto Standby 制御（認証対応）**:
  - 公式 Smart Control アプリや Web UI には表示されない「オートスタンバイ待機時間（Off / 5 分 / 10 分 / 15 分 / 30 分）」をサウンドバーからリアルタイムに読み取り、設定画面から直接変更可能です。
  - ファームウェア 1.0.138 以降で `settings:/system/*` への書き込みに認証（`authMode = setData`）が求められる環境では、変更時のみデバイスパスワードの入力シートを表示し、`HMAC_SHA256` 署名付きで送信します。パスワードはアプリ終了までメモリ上にのみ保持され、ディスクには保存されません。
- **デバイスのパスワード変更（ファクトリーリセット不要）**:
  - 公式 Web UI にパスワード変更画面がない問題に対し、**設定 > ネットワークデバイス > デバイスのパスワード**（または CLI の `./Scripts/change-password.py`）から `HMAC_SHA256_AES256` 認証で `webserver:changePassword` を実行し、ファクトリーリセットなしでパスワードを変更できます。
- **Wake Up Soundbar（ワンクリック & ワンキー強制覚醒）**:
  - サウンドバーがスリープ（Eco Standby）に入って HDMI/eARC オーディオリンクが切断された場合でも、メニューバーの「Wake Up Soundbar」メニュー、または割り当てたグローバルショートカットからワンアクションでサウンドバーを即座に強制覚醒させ、HDMI TV 音声を即復帰させます。
  - AirPlay への切り替えと HDMI への戻しといった手動のワークアラウンドが不要になります。
- **グローバルショートカット**:
  - 自由なキーバインドを登録し、いつでも以下の機能をワンキーで操作可能です：
    - 音量アップ / 音量ダウン / 消音 (Media Key Interception オフ時に割り当て可能)
    - Wake Up Soundbar (スタンバイからの即時強制覚醒・ HDMI 復帰)
    - AMBEO 3D Mode 切替 (On / Off)
    - AMBEO 3D Level 切替 (Light / Standard / Boost)
    - 音声プリセット切替 (Adaptive, Music, Movie, News, Neutral, Sports)
    - Night Mode 切替 (On / Off)
    - Voice Enhancement 切替 (On / Off)
    - 本体 LED 輝度サイクル (全 LED 一括、または LED Bar / AMBEO Logo / Codec LED 個別: Off / 25% / 50% / 100%)


- **ログイン時自動起動 (Launch at Login)**:
  - macOS 13+ の `ServiceManagement` (`SMAppService.mainApp`) に完全準拠し、設定画面からワンクリックで Mac 起動時のバックグラウンド常駐を有効化できます。
- **mDNS デバイス自動検出**:
  - ローカルネットワーク上の AMBEO サウンドバーを自動検出し、IP アドレスの指定なしですぐに接続可能です。

---

## 動作要件

- **OS**: macOS 14.0 (Sonoma) 以降
- **Swift / Xcode**: Swift 6.0+ / Xcode 16+
- **対象機器**: Sennheiser AMBEO Soundbar Mini / Plus / Max

---

## ビルド & パッケージング手順

SPM (Swift Package Manager) を使用してビルドします。Xcode は必ずしも必要ではありません。

### 1. デバッグ実行
```bash
swift run AmbeoCompanion
```

### 2. 開発ビルド
```bash
swift build
```

### 3. リリースバイナリのビルド
```bash
swift build -c release --product AmbeoCompanion
```

### 4. macOS アプリバンドル (`AmbeoCompanion.app`) のパッケージング
付属のパッケージスクリプトを実行することで、Release ビルドのコンパイル、リソース同梱、アドホックコード署名までを自動で行います。

```bash
swift Scripts/PackageApp.swift
```

スクリプトが実行する処理内容：
1. `swift build -c release --product AmbeoCompanion` で最適化バイナリをビルド
2. `AmbeoCompanion.app` の標準バンドル構造 (`Contents/MacOS`, `Contents/Resources`) を生成
3. 実行ファイル、`Info.plist`、アプリアイコン (`AppIcon.icns`)、依存パッケージリソース (`KeyboardShortcuts_KeyboardShortcuts.bundle`) を配置
4. `codesign --deep --force --options runtime --sign - AmbeoCompanion.app` によるアドホックコード署名

### 4. アプリの起動
生成されたアプリバンドルは以下で直接起動できます：

```bash
open AmbeoCompanion.app
```

### 5. `/Applications` へのインストール
ビルド、署名、`/Applications/AmbeoCompanion.app` へのコピー、そして再署名で無効になる権限の再登録は次のスクリプトが行います。

```bash
Scripts/install.sh
```

メディアキーの取得には、イベントを消費する event tap のため、macOS 27.3以降では **システムとアプリの保護の上書き** を **「システム保護を上書き」** で許可する必要があります（「アプリを選択」では動作しません）。macOS 27.0〜27.2 では **デバイスの制御とデータへのアクセス** の権限です。また、**Stealth Rewind** を使用する場合は **オートメーション (`Music.app`)** の権限が必要です。スクリプトは TCC 登録をリセットし、アプリの権限オンボーディングを起動します。各権限の状態を確認し、システム設定を開いてスイッチをオンにしてください。「Set Up Later」で後回しにでき、メニューバーの「Permissions...」からいつでも再確認できます。macOS 27より前では、この権限は「アクセシビリティ」という名称です。

---

## 必要な権限とセキュリティ設定

Magic Keyboard や Mac の音量キーを `CGEventTap` で受け取り、イベントを消費して AMBEO サウンドバーへ転送します。また、**Stealth Rewind** 有効時は AppleEvents で `Music.app` を制御します。

- **システム設定 > プライバシーとセキュリティ > システムとアプリの保護の上書き**（macOS 27.3以降）、**デバイスの制御とデータへのアクセス**（macOS 27.0〜27.2）、または **アクセシビリティ**（それ以前）
- **システム設定 > プライバシーとセキュリティ > オートメーション > Ambeo Companion > ミュージック**（Stealth Rewind 有効時に必要）
- **システム設定 > プライバシーとセキュリティ > ローカルネットワーク**（macOS 15+、mDNS による機器検出に必要）

リストに無い場合は「+」から `/Applications/AmbeoCompanion.app` を追加し、スイッチをオンにします。macOS 27.3以降では「システム保護を上書き」を選び、表示される警告をそれぞれ確認してください。「アプリを選択」の場合、Permissions 画面にメディアキーを取得できない旨が表示されます。「オートメーション」についてはアプリの Permissions 画面で **Allow Access** をクリックして macOS の許可ダイアログを表示させてください。

ローカルネットワーク権限には公開 API が無いため、アプリの Permissions 画面は状態を推定表示します（mDNS がサウンドバーを検出したら Allowed、検出が続かなければ No soundbar found - check Local Network）。

検出できない状態では、メニューバーからサウンドバー操作項目（Preset / AMBEO Mode / AMBEO Level / Night Mode / Voice Enhancement）が消えます。これらは接続中のサウンドバーが無くと表示されないためです。検出が15秒間ゼロのままであればアプリが **Permissions** 窓を自動的に開き、メニューにも **Open Local Network Settings...** が出るので、そこから Ambeo Companion を許可してください。このアプリは常駐（LSUIElement）のため許可ダイアログが出ず、**トグルをオンにするのが唯一の許可方法**です。

`Scripts/install.sh` は再インストールのたびにこの権限をリセットし、該当ペインを自動的に開きます。なお `swift run AmbeoCompanion` ではこの問題は起きません。素のバイナリには `Info.plist` が無く `NSBonjourServices` が適用されないため、ゲートの対象になりません。

再ビルドのたびにアドホック署名のチェックサムが変わるため、画面上はオンのままでも権限が無効になります。`Scripts/install.sh` が各登録をリセットし、権限オンボーディングを起動します。メディアキーや Stealth Rewind が効かないときは、そのスクリプトを実行するか、各画面で一度オフにしてからオンにし直してください。


## AMBEO Standby モードの謎（技術メモ）

AMBEO Soundbar を PC モニタの eARC 経由（例: Dell AW3225QF）で Mac に接続して使うと、Auto Standby（`settings:/system/maxIdleTime`）が直感に反する挙動をすることがあります。これは内部ファームウェア（StreamSDK / `imx8af:playlogic`）の設計に起因しています。

1. **HDMI 入力が「ライブ配信の仮想プレイヤー」として扱われている**
   - AMBEO 内部では AirPlay・Spotify・Bluetooth だけでなく、HDMI 入力も同じ `player:player/data` 上に抽象化されています（`serviceID = "HDMI"`, `live = true`, `audioType = "audioBroadcast"`）。
   - `powermanager` の Auto Standby タイマー（`maxIdleTime`）は、HDMI の音声有無やハード側の無音検知（`uipopcorn:ecoModeState`）ではなく、**`player.state` だけ**を見てカウントを判断しています。
2. **結果として起きる2つの矛盾した現象**
   - **無音でも永遠に Standby に入らない（`player.state == "playing"`）**：本体再起動後・AirPlay 終了後・`ui:/inputs/hdmiTv` 実行後には `stopped -> transitioning -> playing` が走り、Mac が完全無音で ECO モード（`ecoModeState == true`）に入っても `playing` のまま張り付きます。この状態では `maxIdleTime` が一切進みません。
   - **音声再生中でも勝手に Standby に落ちる（`player.state == "transitioning"` / `"stopped"`）**：逆に `player.state` が `transitioning` などのままだと、HDMI から YouTube 等の音声が普通に鳴っていても関係なく `maxIdleTime` 経過で `networkStandby` に突入します。
3. **HDMI-CEC からの起床制限**
   - PC モニタの eARC 配下では、Mac（Playback Device `4`）から AMBEO（Audio System `5`）へ CEC の `System Audio Mode Request`（`0x70`）や `Power On`（`0x44 0x6D`）を送っても、バス上で ACK は返るものの `networkStandby` から起床しません。
4. **Ambeo Companion での対策（Auto Standby 用に HDMI 状態を同期）**
   - **自動スタンバイ** がオフ以外かつ **自動復帰** が **音声再生開始時** のとき、設定オプション **Auto Standby 用に HDMI 状態を同期**（デフォルト ON）を有効にすると、Mac の CoreAudio 再生状態（`isRunning`）と AMBEO の `player.state` を同期します。
     - Mac の無音が **30秒** 続いた時点で、AMBEO がオンラインかつ `HDMI` 入力で `playing` の場合のみ `player:player/control`（`stop`）を送信し、AMBEO 本来の `maxIdleTime` タイマーを確実に開始させます（AirPlay や Spotify など他の入力には一切干渉しません）。
     - Mac で音声再生が始まったときは、`networkStandby` だけでなく `stopped`（`stop` 送信〜Standby 突入までの間）や HDMI の `transitioning` 状態からも `ui:/inputs/hdmiTv` を送って `playing` に復帰させ、音切れや再生中の Standby 落ちを防ぎます。
   - 実機の `powermanager:target`・`player.state`・`ecoModeState`・CoreAudio・デコード済み HDMI-CEC フレームは `swift Scripts/monitor_standby.swift` でリアルタイムに観測できます（CEC 送信を止めたい場合は `--cec-mode listen` または `--cec-mode off` を指定）。

---

## アイコンの再生成 (任意)

アプリアイコンを変更・再生成する場合は、ベクター描画スクリプトを実行すると 1024x1024 PNG から multi-resolution な `.icns` が自動生成されます。

```bash
swift Scripts/GenerateAppIcon.swift
```

---

## ライセンス

[MIT License](LICENSE)
