//! Bounded suffix matching over completed tool calls.
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::VecDeque;

const MAX_PERIOD: usize = 8;
pub type Fingerprint = [u8; 16];

pub fn fingerprint(value: &[u8]) -> Fingerprint {
    let mut prefix = [0; 16];
    prefix.copy_from_slice(&Sha256::digest(value)[..16]);
    prefix
}

#[derive(Default, Serialize, Deserialize)]
pub struct History(VecDeque<(Fingerprint, Fingerprint)>);

impl History {
    pub fn record(&mut self, action: Fingerprint, outcome: Fingerprint) {
        self.0.push_back((action, outcome));
        while self.0.len() > MAX_PERIOD * 2 {
            self.0.pop_front();
        }
    }

    /// Would this action restart two identical, consecutive blocks?
    /// The result of each prior call matters as much as its arguments.
    pub fn cycle(&self, next: Fingerprint) -> Option<usize> {
        let n = self.0.len();
        (1..=MAX_PERIOD.min(n / 2)).find(|&p| {
            self.0[n - p].0 == next
                && (n - p..n).all(|i| self.0[i] == self.0[i - p])
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(n: u8) -> Fingerprint {
        fingerprint(&[n])
    }

    #[test]
    fn one_pass_is_never_enough() {
        let mut h = History::default();
        assert_eq!(h.cycle(key(1)), None);
        h.record(key(1), key(2));
        assert_eq!(h.cycle(key(1)), None);
        h.record(key(1), key(2));
        assert_eq!(h.cycle(key(1)), Some(1));
        assert_eq!(h.cycle(key(3)), None);
    }

    #[test]
    fn all_periods_work_after_the_buffer_wraps() {
        for p in 1..=8 {
            let mut h = History::default();
            for x in 50..100 {
                h.record(key(x), key(x));
            }
            for x in (0..p).cycle().take(2 * p as usize) {
                assert_eq!(h.cycle(key(x)), None);
                h.record(key(x), key(x + 1));
            }
            assert_eq!(h.cycle(key(0)), Some(p as usize));
            assert_eq!(h.0.len(), MAX_PERIOD * 2);
        }
    }

    #[test]
    fn changed_evidence_breaks_the_cycle() {
        let mut h = History::default();
        for (a, b) in [(1, 2), (3, 4), (1, 2), (3, 5)] {
            h.record(key(a), key(b));
        }
        assert_eq!(h.cycle(key(1)), None);
    }

    #[test]
    fn no_match_beyond_the_window() {
        let mut h = History::default();
        for x in (0..9).cycle().take(18) {
            h.record(key(x), key(x));
        }
        assert_eq!(h.cycle(key(0)), None);
    }
}
