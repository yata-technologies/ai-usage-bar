import Foundation

/// OS の優先言語の先頭が日本語なら日本語、それ以外は英語で出す。
let isJapanese: Bool = Locale.preferredLanguages.first?.hasPrefix("ja") ?? false

/// 日本語と英語の文言から、OS の言語に合うほうを返す。
func L(_ ja: String, _ en: String) -> String {
    isJapanese ? ja : en
}
