# AI Usage Bar

Claude と OpenAI（ChatGPT プランの Codex）の**プラン上限に対する使用率**を macOS のメニューバーに出す。

```
C 18% · O 0%        ← 各サービスで効いている枠のうち最大の値（70% で橙・90% で赤）
```

クリックすると枠ごと（5時間・週・モデル別）の使用率・リセット時刻・残り時間が出る。5分ごと、
およびメニューを開いたとき（前回から1分以上たっていれば）に取り直す。

## 入れ方

```bash
brew tap yata-technologies/ai-usage-bar https://github.com/yata-technologies/ai-usage-bar
brew trust yata-technologies/ai-usage-bar   # 新しい Homebrew は外部の tap を信頼するまで読まない
brew install ai-usage-bar
brew services start ai-usage-bar     # メニューバーに常駐（ログイン時にも起動）
ai-usage-bar --print                 # 端末で確かめる
```

private リポジトリなので、`gh auth login` 済み（git の認証ヘルパーに gh が入っている）であること。
ソースからビルドするので Xcode 本体は不要（Command Line Tools で足りる）。

更新は `brew upgrade ai-usage-bar && brew services restart ai-usage-bar`。

## 何を読むか

| サービス | 認証 | 取得元 |
|---|---|---|
| Claude | Claude Code がキーチェーンに置いたログイン（`Claude Code-credentials`） | `api.anthropic.com/api/oauth/usage` |
| OpenAI | Codex CLI のログイン（`~/.codex/auth.json`、`CODEX_HOME` を尊重） | `chatgpt.com/backend-api/wham/usage`。読めなければ `~/.codex/sessions/**.jsonl` の最後の `rate_limits` |

- **トークンは読むだけで更新しない。** 更新すると Claude Code / Codex 側のトークンが入れ替わって
  そちらがログアウトしうるため。期限切れのときは Claude Code / Codex を一度起動すれば直る
- キーチェーンは `/usr/bin/security` 経由で読む（項目の許可リストに入っているので許可ダイアログが出ない）
- どちらも公開 API ではない（Claude Code の `/usage`・Codex の `/status` が使っているもの）。応答の形が変わったら
  `Sources/AIUsageBar/*Provider.swift` を直す

## 開発

```bash
swift build && .build/debug/AIUsageBar --print   # 取得だけ確かめる
scripts/bundle.sh && open dist/AIUsageBar.app    # .app にして動かす
```

リリース: `Version.swift` と `Formula/ai-usage-bar.rb` の版を上げ、`git tag vX.Y.Z && git push --tags`。
