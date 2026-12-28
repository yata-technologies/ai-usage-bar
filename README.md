# AI Usage Bar

A macOS menu bar meter for your **Claude** and **OpenAI (ChatGPT / Codex)** plan usage limits.

The menu shows usage recorded locally by Claude Code and Codex, with a separate entry for each configured Claude Code profile.
The menu bar shows up to 3 accounts picked in **Show in Menu Bar** (the app remembers them), each as a letter (`C` for Claude, `O` for OpenAI) and a small vertical tank.
The tank uses the window under the most pressure (5-hour, weekly, …) and, like a battery, shows how much of the limit is **left**. Full means nothing is used yet; empty (tinted) means the limit is reached. The bars in the menu work the same way.
Hover for each account's window, percentage left and pace, or click for every account's windows and reset times.

Color shows pace, not the amount left: it reflects projected usage at reset if the average pace since the window started continues (equivalently, usage against the budget so far).
Green means up to 80% projected, yellow means over 80% through 100%, and red means over 100% projected or already at the limit. Gray means the pace is unknown.
It rereads local files every 5 minutes and when you open the menu if the last read was more than a minute ago.
The UI is in Japanese when Japanese is your first preferred language in macOS, otherwise English.

[日本語は下にあります](#日本語)

## Install

```sh
brew tap yata-technologies/apps
brew trust yata-technologies/apps    # Homebrew 7+ only loads formulae from taps you trust
brew install ai-usage-bar
brew services start ai-usage-bar     # show in the menu bar (and start at login)
ai-usage-bar --print                 # check from the terminal
```

Builds from source; Command Line Tools are enough (no full Xcode needed). macOS 13 or later.
If Xcode.app is installed, Homebrew requires it to be up to date for your macOS ("Your Xcode … is too outdated");
update it from the App Store, or delete it if you only need the Command Line Tools.

Upgrade: `brew upgrade ai-usage-bar && brew services restart ai-usage-bar`

## Local usage sources

- **Claude** uses the newer of two local records for each Claude Code profile:
  - The usage cache Claude Code keeps in `.claude.json` (`~/.claude.json`, plus `.claude.json` inside `~/.claude` and any `~/.claude-*` profile directory). No setup is needed, and it is also updated by apps that run Claude Code without its terminal UI, such as T3 Code. It is not a documented format, so it may change, and it only moves when Claude Code checks your usage.
  - A snapshot written by Claude Code's [status line](https://code.claude.com/docs/en/statusline#rate-limit-usage) (optional, see below). Claude Code documents 5-hour and weekly subscription limits for Pro, Max, and Ultra. The status line runs only in interactive sessions, so on its own it goes stale if you use Claude Code through another app or `claude -p`.
- **Codex** reads the latest plan usage recorded under `~/.codex/sessions/` (or `$CODEX_HOME/sessions/`). Use Codex CLI with a ChatGPT plan to populate the log.

The menu shows the time of the local observation. A window whose reset time has passed is hidden until a fresh observation arrives. The app uses only local files and does not read authentication credentials. From `.claude.json` it uses only the usage cache.

### Set up the Claude Code status line (optional)

This adds a documented source that updates during interactive sessions. It is required for profiles whose `CLAUDE_CONFIG_DIR` is not `~/.claude` or `~/.claude-*`.

Add `statusLine` to `~/.claude/settings.json` (or to `settings.json` in each `CLAUDE_CONFIG_DIR` profile). Use the absolute binary path returned by `command -v ai-usage-bar`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/opt/homebrew/bin/ai-usage-bar --record-claude-usage"
  }
}
```

This command saves only the usage fields and observation time (plus the profile directory name for custom profiles) in `~/Library/Application Support/AIUsageBar/ClaudeUsage/`. It has no status line output. To keep an existing status line, have its script copy the original stdin to the recorder as well, for example by piping `tee >( /absolute/path/to/ai-usage-bar --record-claude-usage )` into your existing status line command from a Bash script. Reopen Claude Code and send a message to populate the usage snapshot. If you previously selected specific Claude accounts in the menu, select the corresponding profiles again after upgrading.

## Development

```sh
swift build && .build/debug/AIUsageBar --print   # fetch only
.build/debug/AIUsageBar --print -AppleLanguages '(ja)'   # try another language
scripts/bundle.sh && open dist/AIUsageBar.app    # build the .app and run it
```

Release: bump `Sources/AIUsageBar/Version.swift`, tag `vX.Y.Z`, push the tag, then update `url` / `sha256`
in [`yata-technologies/homebrew-apps`](https://github.com/yata-technologies/homebrew-apps) `Formula/ai-usage-bar.rb`.

---

## 日本語

Claude と OpenAI（ChatGPT プランの Codex）の**プラン上限に対する残り**を macOS のメニューバーに出します。
Claude Code と Codex がローカルに記録した使用量を表示します。Claude Code は設定したプロファイルごとに表示します。
メニューバーには「メニューバーに出す」で選んだアカウントを最大3件まで、頭文字（Claude は `C`、OpenAI は `O`）と縦の小さなタンクで並べます（選択は次回起動時にも引き継がれます）。
タンクは5時間・週などの枠のうち最も余裕が少ない枠について、電池のように**上限に対する残り**を示します。満タンなら未使用、空（薄く色が付きます）なら上限に達しています。メニュー内の横バーも同じ見せ方です。
マウスを載せると各アカウントの対象枠・残り・ペースが、クリックすると各枠の詳細とリセット時刻が出ます。

色は残りの量ではなくペースを表し、枠の開始から今までの平均ペースを続けた場合のリセット時の予測使用率（＝目安に対する使用量）で決まります。
80%以下は緑、80%超〜100%以下は黄、100%を超える見込み、またはすでに上限に達していれば赤です。判定できない枠は灰色です。
5分ごと、およびメニューを開いたとき（前回の読み取りから1分以上たっていれば）にローカルファイルを読み直します。
表示は macOS の優先言語の先頭が日本語なら日本語、それ以外は英語です。

### 入れ方

```sh
brew tap yata-technologies/apps
brew trust yata-technologies/apps    # Homebrew 7 以降は信頼した tap の Formula しか読まない
brew install ai-usage-bar
brew services start ai-usage-bar     # メニューバーに常駐（ログイン時にも起動）
ai-usage-bar --print                 # 端末で確かめる
```

ソースからビルドします。Xcode 本体は不要（Command Line Tools で足ります）。macOS 13 以降。
Xcode.app が入っている場合は、macOS に合った版でないと Homebrew が止まります（「Your Xcode … is too outdated」）。
App Store で更新するか、Command Line Tools だけで足りるなら Xcode.app を消してください。

### 取得元と設定

- **Claude** は、Claude Code のプロファイルごとに、次の2つのローカル記録のうち新しいほうを使います。
  - Claude Code が `.claude.json` に残す使用量のキャッシュ（`~/.claude.json` と、`~/.claude`・`~/.claude-*` の中の `.claude.json`）。設定は不要で、T3 Code のように端末の画面を使わずに Claude Code を動かすアプリでも更新されます。公開された形式ではないため変わる可能性があり、Claude Code が使用量を確認したときにだけ更新されます。
  - Claude Code の[公式ステータスライン](https://code.claude.com/docs/en/statusline#rate-limit-usage)から保存した記録（任意）。公式資料で5時間枠と週次枠の対象として案内されているプランは Pro・Max・Ultra です。ステータスラインは対話セッションでしか動かないため、他のアプリや `claude -p` で使っている間は更新されません。
- **Codex** は `~/.codex/sessions/`（`CODEX_HOME` を設定済みならその配下）のセッション記録を読みます。ChatGPT プランで Codex CLI を使うと使用量が記録されます。

ステータスラインの設定は任意です。`CLAUDE_CONFIG_DIR` が `~/.claude`・`~/.claude-*` 以外のプロファイルでは必要です。設定する場合は、Claude Code の `~/.claude/settings.json`（プロファイルを分けている場合は各 `CLAUDE_CONFIG_DIR` の `settings.json`）に、上の [設定例](#set-up-the-claude-code-status-line-optional) の `statusLine` を追加してください。コマンドには `command -v ai-usage-bar` で表示される絶対パスを使います。既存のステータスラインを残す場合は、そのスクリプトで同じ標準入力を記録コマンドにも渡します。設定後、Claude Code を開き直してメッセージを送ると記録が作られます。以前のバージョンで Claude の表示対象を選んでいた場合は、アップグレード後にプロファイルを選び直してください。

バーが読むのはローカルファイルだけです。認証情報は読み取りません。`.claude.json` から使うのは使用量のキャッシュだけです。メニューには記録時刻が表示され、リセット時刻を過ぎた枠は新しい値が記録されるまで非表示になります。

## License

MIT
