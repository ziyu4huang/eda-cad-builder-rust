//! Hidden tests for the two-value (asymmetric) enclosure form in the KLayout
//! deck importer.
//!
//! Compiles against the seed crate (only the pre-existing `importer::import`
//! API, `Check` and `Deck` are referenced); the seed fails at runtime because
//! the two-value form is not translated yet.

use rustdrc_geom::Metric;
use rustdrc_rules::importer::{Format, import};
use rustdrc_rules::{Check, Deck};
use std::path::PathBuf;

fn scratch(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("rustdrc-pack-{}-{name}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("create scratch dir");
    dir
}

fn import_klayout(name: &str, deck: &str) -> Deck {
    let dir = scratch(name);
    let path = dir.join("main.drc");
    std::fs::write(&path, deck).expect("write deck");
    let deck = import(&path, Format::KLayout, 1_000_000).expect("import deck");
    let _ = std::fs::remove_dir_all(&dir);
    deck
}

fn expect_enclosure(deck: &Deck, id: &str, want: (&str, &str, i64, Option<i64>)) {
    let Some(rule) = deck.rules.iter().find(|rule| rule.id == id) else {
        panic!("rule {id} missing: {:?}", deck.rules);
    };
    match &rule.check {
        Check::Enclosure {
            outer,
            inner,
            min_nm,
            opposite_nm,
        } => assert_eq!(
            (outer.as_str(), inner.as_str(), *min_nm, *opposite_nm),
            want,
            "unexpected check for {id}"
        ),
        other => panic!("unexpected check kind for {id}: {other:?}"),
    }
}

#[test]
fn asymmetric_enclosing_and_enclosed_translate_to_opposite_nm() {
    let deck = import_klayout(
        "asym",
        "\
m1 = input(8, 0)
v1 = polygons('19/0')
asym = m1.enclosing(v1, 0.01, 0.05)
asym.output(\"V1.asym\", \"asym\")
m1.enclosed(v1, 0.005, 0.05).output(\"V1.rev\", \"rev\")
",
    );
    assert!(
        deck.import_diagnostics.is_empty(),
        "unexpected diagnostics: {:?}",
        deck.import_diagnostics
    );
    expect_enclosure(&deck, "V1.asym", ("m1", "v1", 10, Some(50)));
    expect_enclosure(&deck, "V1.rev", ("v1", "m1", 5, Some(50)));
    assert_eq!(deck.rules.len(), 2);
}

#[test]
fn invalid_two_value_enclosures_are_rejected_as_diagnostics() {
    let deck = import_klayout(
        "invalid",
        "\
m1 = input(8, 0)
v1 = polygons('19/0')
bad = m1.enclosing(v1, 0.05, 0.01)
bad.output(\"V1.bad\", \"opposite below minimum\")
metric = m1.enclosing(v1, 0.01, 0.05, euclidian)
metric.output(\"V1.metric\", \"two values plus metric\")
",
    );
    assert!(
        deck.rules.is_empty(),
        "invalid forms must not become rules: {:?}",
        deck.rules
    );
    let codes: Vec<&str> = deck
        .import_diagnostics
        .iter()
        .map(|diagnostic| diagnostic.code.as_str())
        .collect();
    assert!(
        codes.contains(&"import.rule"),
        "opposite < minimum must hit the rule validation: {codes:?}"
    );
    assert!(
        codes.contains(&"import.klayout.unsupported"),
        "a metric after two distances must stay unsupported: {codes:?}"
    );
}

#[test]
fn single_value_enclosures_and_other_operators_are_unchanged() {
    let deck = import_klayout(
        "regression",
        "\
m1 = input(8, 0)
v1 = polygons('19/0')
sym = m1.enclosing(v1, 0.01)
sym.output(\"V1.sym\", \"sym\")
sep = m1.separation(v1, 0.01, projection)
sep.output(\"V1.sep\", \"sep\")
",
    );
    assert!(
        deck.import_diagnostics.is_empty(),
        "unexpected diagnostics: {:?}",
        deck.import_diagnostics
    );
    expect_enclosure(&deck, "V1.sym", ("m1", "v1", 10, None));
    let Some(rule) = deck.rules.iter().find(|rule| rule.id == "V1.sep") else {
        panic!("rule V1.sep missing: {:?}", deck.rules);
    };
    match &rule.check {
        Check::TwoLayerSpacing {
            a,
            b,
            min_nm,
            metric,
            allow_interaction,
        } => {
            assert_eq!((a.as_str(), b.as_str(), *min_nm), ("m1", "v1", 10));
            assert_eq!(*metric, Metric::Projection);
            assert!(!*allow_interaction);
        }
        other => panic!("unexpected check kind for V1.sep: {other:?}"),
    }
    assert_eq!(deck.rules.len(), 2);
}
