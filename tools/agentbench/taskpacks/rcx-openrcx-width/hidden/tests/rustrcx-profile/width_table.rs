//! Hidden tests for OpenRCX WIDTH Table hardening in `parse_openrcx_rules`.
//!
//! Compiles against the seed crate (only the pre-existing public API is
//! referenced); the seed fails at runtime because comments are rejected and
//! the declared count is ignored.

use rustrcx_profile::{OpenRcxRules, ProfileError, parse_openrcx_rules};

const TWO_WIDTHS: &str = "\
Extraction Rules for OpenRCX
LayerCount 2
Metal 1 OVER
WIDTH Table 2 entries: 0.42 0.16 # m1 calibration points
Metal 1 OVER 0
DIST count 1 width 0.42
0.42 0.000030 0.000022 0.0
END DIST
Metal 1 OVER 0
DIST count 1 width 0.16
0.16 0.000040 0.000025 0.0
END DIST
Metal 2 OVER
WIDTH Table 1 entries: 0.20
Metal 2 OVER 1
DIST count 1 width 0.20
0.20 0.000010 0.000006 0.0
END DIST
";

#[test]
fn parses_width_table_with_trailing_comment_and_declared_count() {
    let rules: OpenRcxRules = parse_openrcx_rules(TWO_WIDTHS).expect("parse openrcx rules");
    assert_eq!(rules.layer_count, 2);
    assert_eq!(
        rules.widths_um.get(&1),
        Some(&vec![0.16, 0.42]),
        "both calibrated widths registered, sorted ascending"
    );
    assert_eq!(rules.default_width(1), Some(0.16));
    assert_eq!(
        rules.cap_tables.get(&(1, 0.42f64.to_bits(), 0, None)),
        Some(&vec![[0.42, 0.000030, 0.000022]]),
        "cap rows keyed by the bit pattern of the calibrated width"
    );
    assert_eq!(
        rules.cap_tables.get(&(1, 0.16f64.to_bits(), 0, None)),
        Some(&vec![[0.16, 0.000040, 0.000025]]),
    );
    assert_eq!(rules.isolated_side_cap(1, 0), Some(0.000025));
    assert_eq!(rules.default_width(2), Some(0.20));
}

#[test]
fn width_table_count_mismatch_is_rejected_as_invalid() {
    let too_few = "\
Extraction Rules for OpenRCX
LayerCount 1
Metal 1 OVER
WIDTH Table 2 entries: 0.16
Metal 1 OVER 0
DIST count 1 width 0.16
0.16 0.000040 0.000025 0.0
END DIST
";
    let too_many = "\
Extraction Rules for OpenRCX
LayerCount 1
Metal 1 OVER
WIDTH Table 1 entries: 0.16 0.42
Metal 1 OVER 0
DIST count 1 width 0.16
0.16 0.000040 0.000025 0.0
END DIST
";
    for (name, text) in [("too few", too_few), ("too many", too_many)] {
        match parse_openrcx_rules(text) {
            Err(ProfileError::Invalid(message)) => {
                assert!(
                    message.contains("WIDTH Table"),
                    "{name}: error must mention WIDTH Table: {message}"
                );
            }
            Ok(_) => panic!("{name}: a truncated/corrupt WIDTH Table must be rejected"),
            Err(error) => panic!("{name}: unexpected error variant: {error:?}"),
        }
    }
}

#[test]
fn zero_count_width_table_and_clean_decks_parse_without_changes() {
    let zero = "\
Extraction Rules for OpenRCX
LayerCount 1
Metal 1 OVER
WIDTH Table 0 entries:
Metal 1 OVER 0
DIST count 1 width 0.16
0.16 0.000040 0.000025 0.0
END DIST
";
    let rules = parse_openrcx_rules(zero).expect("empty WIDTH Table is legal");
    assert_eq!(
        rules.widths_um.get(&1),
        Some(&vec![0.16]),
        "the DIST block still registers the metal width"
    );
    assert_eq!(rules.default_width(1), Some(0.16));
    assert_eq!(rules.isolated_side_cap(1, 0), Some(0.000025));

    let clean = "\
Extraction Rules for OpenRCX
LayerCount 2
Metal 1 OVER
WIDTH Table 1 entries: 0.16
Metal 1 OVER 0
DIST count 1 width 0.16
0.16 0.000040 0.000025 0.0
END DIST
Metal 1 RESOVER 0
DIST count 1 width 0.16
0.16 0.0 0.0 0.6875
END DIST
";
    let rules = parse_openrcx_rules(clean).expect("comment-free deck unchanged");
    assert_eq!(rules.widths_um.get(&1), Some(&vec![0.16]));
    assert_eq!(rules.res_over.get(&(1, 0)), Some(&vec![0.6875]));
}
