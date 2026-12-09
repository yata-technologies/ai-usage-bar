# AI Usage Bar

A macOS menu bar meter for your **Claude** and **OpenAI (ChatGPT / Codex)** plan usage limits.

```
▕████░░░░░░▏      ← Claude: highest active limit (orange at 70%, red at 90%)
▕██░░░░░░░░▏      ← OpenAI
```

The menu bar shows just a small two-bar gauge (Claude on top, OpenAI below) to keep it narrow; hover for the numbers.
Click it to see every window (5-hour, weekly, per-model) with a progress bar, reset time and time remaining.
It refreshes every 5 minutes, and when you open the menu if the data is older than a minute.
The UI is in Japanese when Japanese is your first preferred language in macOS, otherwise English.

[日本語は下にあります](#日本語)

## Install

```sh
brew install yata-technologies/apps/ai-usage-bar
brew services start ai-usage-bar     # show in the menu bar (and start at login)
ai-usage-bar --print                 # check from the terminal
```

Builds from source; Command Line Tools are enough (no full Xcode needed). macOS 13 or later.

Upgrade: `brew upgrade ai-usage-bar && brew services restart ai-usage-bar`

## Requirements

You need to be signed in on the same Mac with the CLI of each service you want to see:

| Provider | Sign-in it reuses | Where it reads from |
|---|---|---|
| Claude | Claude Code (`claude` → `/login`; stored in the login keychain as `Claude Code-credentials`) | `api.anthropic.com/api/oauth/usage` |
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

Claude と OpenAI（ChatGPT プランの Codex）の**プラン上限に対する使用率**を macOS のメニューバーに出します。
メニューバーには幅を取らないよう小さなゲージだけを出します（上が Claude・下が OpenAI。各サービスで効いている枠のうち最大の値で、70% で橙・90% で赤。数値はマウスを載せると出ます）。
クリックすると枠ごと（5時間・週・モデル別）の
使用率・リセット時刻・残り時間が出ます。5分ごと、およびメニューを開いたとき（前回から1分以上たっていれば）に取り直します。
表示は macOS の優先言語の先頭が日本語なら日本語、それ以外は英語です。

### 入れ方

```sh
brew install yata-technologies/apps/ai-usage-bar
brew services start ai-usage-bar     # メニューバーに常駐（ログイン時にも起動）
ai-usage-bar --print                 # 端末で確かめる
```

ソースからビルドします。Xcode 本体は不要（Command Line Tools で足ります）。macOS 13 以降。

### 前提

同じ Mac で、見たいサービスの CLI にログインしていること。

- Claude: Claude Code にログイン済み（キーチェーンの `Claude Code-credentials`）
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
