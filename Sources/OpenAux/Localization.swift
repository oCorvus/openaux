import Foundation

/// Text in the user's language. The key is the English text itself, so English needs no strings file
/// and anything missing falls back to English. Translations: Resources/<language>.lproj/Localizable.strings
/// (copied into the app by scripts/build-app.sh, checked by scripts/check-strings.py).
/// Placeholders are always %@ (or %1$@, %2$@ to reorder); write %% for a percent sign when there are any.
func L(_ key: String, _ args: Any...) -> String {
    let text = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return args.isEmpty ? text : String(format: text, arguments: args.map { "\($0)" })
}
