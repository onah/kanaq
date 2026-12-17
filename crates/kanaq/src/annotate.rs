//! Core logic for `kanaq annotate`: the romaji reading of a line, written as
//! a second column so that fzf's own matcher (fast, and streaming while the
//! candidates are still being listed) can search Japanese text by romaji.
//!
//! Kept free of I/O; `commands/annotate.rs` is the CLI wrapper.

use migemo_core::MigemoSearcher;

/// `line` with every kana and kanji run replaced by its romaji reading, and
/// everything else (ASCII, symbols, kanji missing from the dictionary) kept
/// as written. Keeping the rest means one column holds all there is to
/// search: "202610_te" still hits, and so does a kanji typed through an IME
/// when the dictionary has no reading for it.
///
/// Morae are spelled the way `migemo-core` indexes them (Hepburn: shi, chi,
/// tsu, fu), except that the "ji" sound comes out as "ji" rather than the
/// index's "zi", since Hepburn typists would never reach "zi".
pub fn reading(searcher: &MigemoSearcher, line: &str) -> String {
    let mut out = String::with_capacity(line.len() * 2);
    for segment in searcher.inspect(line) {
        let romaji = segment.morae.concat();
        // A segment that reads as itself (ASCII and symbols, lowercased by
        // the index) or not at all (unknown kanji) is kept as written.
        if segment.morae.is_empty() || romaji == segment.text.to_lowercase() {
            out.push_str(&segment.text);
        } else {
            for mora in &segment.morae {
                out.push_str(hepburn(mora));
            }
        }
    }
    out
}

/// The Hepburn spelling of an indexed mora. The index spells the "ji" sound
/// (and its sokuon-doubled form) "zi", sharing it between its two kana the
/// way "zu" is shared; every other mora is already in Hepburn.
fn hepburn(mora: &str) -> &str {
    match mora {
        "zi" => "ji",
        "zzi" => "jji",
        other => other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use migemo_core::SkkDictionary;

    fn searcher() -> MigemoSearcher {
        // "\u{3051}\u{3044}\u{3072} /\u{7d4c}\u{8cbb}/" reads as
        // "keihi /<keihi in kanji>/".
        let text = ";; okuri-nasi entries.\n\u{3051}\u{3044}\u{3072} /\u{7d4c}\u{8cbb}/\n";
        let (bytes, _, had_errors) = encoding_rs::EUC_JP.encode(text);
        assert!(!had_errors);
        MigemoSearcher::new(SkkDictionary::from_bytes(&bytes))
    }

    #[test]
    fn kanji_and_kana_become_romaji_and_the_rest_is_kept() {
        // "\u{7d4c}\u{8cbb}" is keihi in kanji, "\u{30c6}\u{30b9}\u{30c8}" is
        // tesuto in katakana.
        assert_eq!(
            reading(
                &searcher(),
                "202610_\u{7d4c}\u{8cbb}/\u{30c6}\u{30b9}\u{30c8}.txt"
            ),
            "202610_keihi/tesuto.txt"
        );
    }

    #[test]
    fn ascii_keeps_its_case() {
        assert_eq!(reading(&searcher(), "Docs/README.md"), "Docs/README.md");
    }

    #[test]
    fn kanji_missing_from_the_dictionary_is_kept() {
        // "\u{8a00}" is a kanji the test dictionary has no reading for.
        assert_eq!(reading(&searcher(), "a\u{8a00}b"), "a\u{8a00}b");
    }

    #[test]
    fn ji_is_spelled_in_hepburn() {
        // "\u{3058}\u{3080}" reads jimu, "\u{3071}\u{3063}\u{3058}" reads paji
        // with a sokuon before ji.
        assert_eq!(reading(&searcher(), "\u{3058}\u{3080}"), "jimu");
        assert_eq!(reading(&searcher(), "\u{3071}\u{3063}\u{3058}"), "pajji");
    }
}
