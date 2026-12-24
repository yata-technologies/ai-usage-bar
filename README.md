# AI Usage Bar

A macOS menu bar meter for your **Claude** and **OpenAI (ChatGPT / Codex)** plan usage limits.

Every Claude account you are signed in to with Claude Code (e.g. a personal plan and a Team plan via `CLAUDE_CONFIG_DIR`) and Codex are fetched and listed in the menu.
The menu bar shows up to 3 accounts picked in **Show in Menu Bar** (the app remembers them), each as a letter (Claude plan initial such as `M` / `T`, `O` for OpenAI) and a small vertical tank.
The tank uses the window under the most pressure (5-hour, weekly, …) and, like a battery, shows how much of the limit is **left**. Full means nothing is used yet; empty (tinted) means the limit is reached. The bars in the menu work the same way.
Hover for each account's window, percentage left and pace, or click for every account's windows and reset times.

Color shows pace, not the amount left: it reflects projected usage at reset if the average pace since the window started continues (equivalently, usage against the budget so far).
Green means up to 80% projected, yellow means over 80% through 100%, and red means over 100% projected or already at the limit. Gray means the pace is unknown.
It refreshes every 5 minutes, and when you open the menu if the data is older than a minute.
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

## Requirements

You need to be signed in on the same Mac with the CLI of each service you want to see:

| Provider | Sign-in it reuses | Where it reads from |
|---|---|---|
| Claude | Claude Code (`claude` → `/login`; stored in the login keychain as `Claude Code-credentials`, or `Claude Code-credentials-xxxxxxxx` per `CLAUDE_CONFIG_DIR`; all are read) | `api.anthropic.com/api/oauth/usage` |
| OpenAI | Codex CLI with a ChatGPT plan (`codex login`; `~/.codex/auth.json`, honours `CODEX_HOME`) | `chatgpt.com/backend-api/wham/usage`, falling back to the last `rate_limits` in `~/.codex/sessions/**.jsonl` |

A provider you are not signed in to just shows `–`.

## Notes

- **Unofficial.** These are the same endpoints Claude Code's `/usage` and Codex's `/status` use. They are not public APIs
  and may change without notice; if a provider stops showing, see `Sources/AIUsageBar/*Provider.swift`.
- **Read-only, no token refresh.** Tokens are only read, never refreshed, so the app can't sign Claude Code or Codex out.
  If a token has expired, open Claude Code / Codex once and it will be renewed.
- The keychain is read through `/usr/bin/security`, which is already on the item's access list, so no keychain prompt appears.
- Nothing is sent anywhere except the two provider endpoints above.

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
Claude Code でログインしている Claude のアカウント（`CLAUDE_CONFIG_DIR` で分けた個人プランと Team など）と Codex を全部取得し、メニューに並べます。
メニューバーには「メニューバーに出す」で選んだアカウントを最大3件まで、頭文字（Claude はプランの頭文字 `M` / `T` など、OpenAI は `O`）と縦の小さなタンクで並べます（選択は次回起動時にも引き継がれます）。
タンクは5時間・週などの枠のうち最も余裕が少ない枠について、電池のように**上限に対する残り**を示します。満タンなら未使用、空（薄く色が付きます）なら上限に達しています。メニュー内の横バーも同じ見せ方です。
マウスを載せると各アカウントの対象枠・残り・ペースが、クリックすると各枠の詳細とリセット時刻が出ます。

色は残りの量ではなくペースを表し、枠の開始から今までの平均ペースを続けた場合のリセット時の予測使用率（＝目安に対する使用量）で決まります。
80%以下は緑、80%超〜100%以下は黄、100%を超える見込み、またはすでに上限に達していれば赤です。判定できない枠は灰色です。
5分ごと、およびメニューを開いたとき（前回から1分以上たっていれば）に取り直します。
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

### 前提

同じ Mac で、見たいサービスの CLI にログインしていること。

- Claude: Claude Code にログイン済み（キーチェーンの `Claude Code-credentials`、`CLAUDE_CONFIG_DIR` ごとの `Claude Code-credentials-xxxxxxxx` も全部読みます）
- OpenAI: Codex CLI に ChatGPT プランでログイン済み（`~/.codex/auth.json`）

ログインしていないサービスは `–` になります。

### 注意

- **非公式です。** Claude Code の `/usage`・Codex の `/status` が使っているのと同じ口を読んでいます。公開 API ではないので、
  形が変わると取れなくなることがあります
- **トークンは読むだけで更新しません。** 更新すると Claude Code / Codex 側がログアウトしうるためです。
  期限切れのときは Claude Code / Codex を一度起動すれば直ります
- 通信先は上の2か所だけです

## License

MIT
