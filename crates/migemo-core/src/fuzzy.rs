//! fzf-style fuzzy matching for ASCII text: the query's chars must appear in
//! the text in order, but not next to each other ("tipen" hits
//! "This Is A Pen"). Kept to ASCII runs on purpose: over the long readings
//! of Japanese text such a loose match would hit nearly everything (see
//! docs/migemo_ja.md).

/// Score for each matched char.
const MATCH: i64 = 40;
/// Extra for a match at the start of a word.
const WORD_START: i64 = 30;
/// Extra for a match right after the previous matched char.
const CONSECUTIVE: i64 = 15;
/// Cost of each text char skipped between two matched chars.
const GAP: i64 = 1;

/// Upper bound of one char's score. A contiguous match scores at least 100
/// per char (`score_match`), so a fuzzy hit never outranks one.
#[cfg(test)]
const MAX_PER_CHAR: i64 = MATCH + WORD_START + CONSECUTIVE;

/// The best in-order placement of `query` (lowercase ASCII, no whitespace)
/// in `text`: its score and the matched char indices into `text`. Matching
/// ignores case; word starts are the first char, a char after a non-
/// alphanumeric one, and an uppercase char after a lowercase one or a digit.
pub fn fuzzy_match(text: &[char], query: &[char]) -> Option<(i64, Vec<usize>)> {
    let (n, m) = (text.len(), query.len());
    if m == 0 || m > n || !is_subsequence(text, query) {
        return None;
    }

    // best[i][j]: highest score with query[i] matched at text[j]; from[i][j]
    // is where query[i - 1] was matched on that best path.
    const NONE: i64 = i64::MIN;
    let mut best = vec![vec![NONE; n]; m];
    let mut from = vec![vec![usize::MAX; n]; m];
    for i in 0..m {
        // Best earlier placement across a gap: the max of best[i-1][k] + k
        // over k <= j - 2, which becomes best[i-1][k] - (j - k - 1) * GAP
        // once j is known.
        let mut gap_best = NONE;
        let mut gap_from = usize::MAX;
        for j in 0..n {
            if i > 0 && j >= 2 {
                let k = j - 2;
                let prev = best[i - 1][k];
                if prev != NONE && prev + k as i64 * GAP > gap_best {
                    gap_best = prev + k as i64 * GAP;
                    gap_from = k;
                }
            }
            if !text[j].eq_ignore_ascii_case(&query[i]) {
                continue;
            }
            let own = MATCH
                + if is_word_start(text, j) {
                    WORD_START
                } else {
                    0
                };
            if i == 0 {
                best[i][j] = own;
                continue;
            }
            let mut top = NONE;
            let mut top_from = usize::MAX;
            if j >= 1 && best[i - 1][j - 1] != NONE {
                top = best[i - 1][j - 1] + CONSECUTIVE;
                top_from = j - 1;
            }
            if gap_best != NONE && gap_best - (j as i64 - 1) * GAP > top {
                top = gap_best - (j as i64 - 1) * GAP;
                top_from = gap_from;
            }
            if top != NONE {
                best[i][j] = top + own;
                from[i][j] = top_from;
            }
        }
    }

    let (end, &score) = best[m - 1]
        .iter()
        .enumerate()
        .filter(|(_, s)| **s != NONE)
        .max_by_key(|(j, s)| (**s, std::cmp::Reverse(*j)))?;
    let mut positions = vec![0; m];
    let mut j = end;
    for i in (0..m).rev() {
        positions[i] = j;
        j = from[i][j];
    }
    Some((score, positions))
}

fn is_subsequence(text: &[char], query: &[char]) -> bool {
    let mut q = query.iter();
    let mut want = q.next();
    for c in text {
        if let Some(w) = want
            && c.eq_ignore_ascii_case(w)
        {
            want = q.next();
        }
    }
    want.is_none()
}

fn is_word_start(text: &[char], j: usize) -> bool {
    if j == 0 {
        return true;
    }
    let (prev, c) = (text[j - 1], text[j]);
    !prev.is_ascii_alphanumeric() || (c.is_ascii_uppercase() && !prev.is_ascii_uppercase())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn chars(s: &str) -> Vec<char> {
        s.chars().collect()
    }

    fn hit(text: &str, query: &str) -> Option<(i64, Vec<usize>)> {
        fuzzy_match(&chars(text), &chars(query))
    }

    #[test]
    fn matches_across_words_in_order() {
        let (_, pos) = hit("This Is A Pen", "tipen").unwrap();
        assert_eq!(pos, vec![0, 5, 10, 11, 12]);
    }

    #[test]
    fn needs_every_char_in_order() {
        assert!(hit("This Is A Pen", "tipne").is_none());
        assert!(hit("abc", "abcd").is_none());
        assert!(hit("abc", "").is_none());
    }

    #[test]
    fn prefers_word_starts_over_earlier_inner_chars() {
        // "pn" could match inside "open" (o-p-e-n) but the word starts of
        // "A Pen" ... "pen" give a higher score than scattered inner chars.
        let (_, pos) = hit("open pen", "pn").unwrap();
        assert_eq!(pos, vec![5, 7]);
    }

    #[test]
    fn camel_case_humps_count_as_word_starts() {
        let (_, pos) = hit("fooBarBaz", "bb").unwrap();
        assert_eq!(pos, vec![3, 6]);
    }

    #[test]
    fn consecutive_run_beats_scattered_match() {
        let (tight, _) = hit("xx pen", "pen").unwrap();
        let (loose, _) = hit("pxexn", "pen").unwrap();
        assert!(tight > loose);
    }

    #[test]
    fn score_stays_below_a_contiguous_match() {
        let (score, _) = hit("pen", "pen").unwrap();
        assert!(score <= 3 * MAX_PER_CHAR);
        const { assert!(MAX_PER_CHAR < 100) };
    }
}
