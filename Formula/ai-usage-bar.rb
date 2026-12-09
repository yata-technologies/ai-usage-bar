class AiUsageBar < Formula
  desc "Menu bar meter for Claude and OpenAI (Codex) plan usage limits"
  homepage "https://github.com/yata-technologies/ai-usage-bar"
  url "https://github.com/yata-technologies/ai-usage-bar.git",
      tag: "v0.1.0"
  version "0.1.0"
  head "https://github.com/yata-technologies/ai-usage-bar.git", branch: "main"

  depends_on macos: :ventura

  def install
    system "scripts/bundle.sh", buildpath/"dist"
    prefix.install buildpath/"dist/AIUsageBar.app"
    bin.write_exec_script prefix/"AIUsageBar.app/Contents/MacOS/AIUsageBar"
    mv bin/"AIUsageBar", bin/"ai-usage-bar"
  end

  service do
    run [opt_prefix/"AIUsageBar.app/Contents/MacOS/AIUsageBar"]
    keep_alive successful_exit: false
    process_type :interactive
  end

  def caveats
    <<~EOS
      メニューバーに常駐させる（ログイン時にも起動する）:
        brew services start ai-usage-bar
      取得できるか確かめる:
        ai-usage-bar --print
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/ai-usage-bar --version")
  end
end
