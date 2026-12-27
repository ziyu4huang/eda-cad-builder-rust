//! Hidden tests for the `FloatingWellTap` ERC class.
//!
//! Everything here compiles against the seed crate: only the pre-existing
//! public API is referenced; the new kind is observed through its serialized
//! name so the seed fails at runtime, not at compile time.

use rustlvs_erc::{Issue, IssueKind, Severity, check};
use rustlvs_netlist::{Circuit, Pdk, ResourceLimits, Setup, parse_spice};
use serde::Serialize;
use serde::ser::{Error as SerError, Impossible, Serializer};

/// A clean inverter plus a gate-tied strap on a free net: the classic floating
/// well tap that no existing class catches.
const TAP: &str = "\
.subckt chip a vdd vss
mp0 y a vdd vdd pmos w=1u l=0.5u
mn0 y a vss vss nmos w=1u l=0.5u
mt0 nw nw nw nw pmos w=1u l=0.5u
.ends
";

fn setup() -> Setup {
    Pdk::default().setup().expect("built-in PDK setup")
}

fn run(text: &str) -> Vec<Issue> {
    let setup = setup();
    let limits = ResourceLimits::default();
    let circuit: Circuit = parse_spice(text, &setup, &limits).expect("parse spice deck");
    check(&circuit, Some("chip"), &setup, &limits)
        .expect("erc check")
        .issues
}

/// Captures the serde variant name of an `IssueKind` without needing a JSON
/// stack in this crate (no serde_json dependency available).
#[derive(Default)]
struct VariantNames(Vec<&'static str>);

#[derive(Debug)]
struct UnitOnly(String);

impl std::fmt::Display for UnitOnly {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for UnitOnly {}

impl SerError for UnitOnly {
    fn custom<T: std::fmt::Display>(message: T) -> Self {
        Self(message.to_string())
    }
}

fn unsupported(what: &'static str) -> UnitOnly {
    UnitOnly(format!("unsupported serialization of {what}"))
}

impl<'s> Serializer for &'s mut VariantNames {
    type Ok = ();
    type Error = UnitOnly;
    type SerializeSeq = Impossible<(), UnitOnly>;
    type SerializeTuple = Impossible<(), UnitOnly>;
    type SerializeTupleStruct = Impossible<(), UnitOnly>;
    type SerializeTupleVariant = Impossible<(), UnitOnly>;
    type SerializeMap = Impossible<(), UnitOnly>;
    type SerializeStruct = Impossible<(), UnitOnly>;
    type SerializeStructVariant = Impossible<(), UnitOnly>;

    fn serialize_bool(self, _: bool) -> Result<(), UnitOnly> {
        Err(unsupported("bool"))
    }
    fn serialize_i8(self, _: i8) -> Result<(), UnitOnly> {
        Err(unsupported("i8"))
    }
    fn serialize_i16(self, _: i16) -> Result<(), UnitOnly> {
        Err(unsupported("i16"))
    }
    fn serialize_i32(self, _: i32) -> Result<(), UnitOnly> {
        Err(unsupported("i32"))
    }
    fn serialize_i64(self, _: i64) -> Result<(), UnitOnly> {
        Err(unsupported("i64"))
    }
    fn serialize_u8(self, _: u8) -> Result<(), UnitOnly> {
        Err(unsupported("u8"))
    }
    fn serialize_u16(self, _: u16) -> Result<(), UnitOnly> {
        Err(unsupported("u16"))
    }
    fn serialize_u32(self, _: u32) -> Result<(), UnitOnly> {
        Err(unsupported("u32"))
    }
    fn serialize_u64(self, _: u64) -> Result<(), UnitOnly> {
        Err(unsupported("u64"))
    }
    fn serialize_f32(self, _: f32) -> Result<(), UnitOnly> {
        Err(unsupported("f32"))
    }
    fn serialize_f64(self, _: f64) -> Result<(), UnitOnly> {
        Err(unsupported("f64"))
    }
    fn serialize_char(self, _: char) -> Result<(), UnitOnly> {
        Err(unsupported("char"))
    }
    fn serialize_bytes(self, _: &[u8]) -> Result<(), UnitOnly> {
        Err(unsupported("bytes"))
    }
    fn serialize_str(self, _: &str) -> Result<(), UnitOnly> {
        Err(unsupported("str"))
    }
    fn serialize_none(self) -> Result<(), UnitOnly> {
        Err(unsupported("none"))
    }
    fn serialize_some<T: ?Sized + Serialize>(self, _: &T) -> Result<(), UnitOnly> {
        Err(unsupported("some"))
    }
    fn serialize_unit(self) -> Result<(), UnitOnly> {
        Err(unsupported("unit"))
    }
    fn serialize_unit_struct(self, _: &'static str) -> Result<(), UnitOnly> {
        Err(unsupported("unit struct"))
    }
    fn serialize_unit_variant(
        self,
        _: &'static str,
        _: u32,
        variant: &'static str,
    ) -> Result<(), UnitOnly> {
        self.0.push(variant);
        Ok(())
    }
    fn serialize_newtype_struct<T: ?Sized + Serialize>(
        self,
        _: &'static str,
        _: &T,
    ) -> Result<(), UnitOnly> {
        Err(unsupported("newtype struct"))
    }
    fn serialize_newtype_variant<T: ?Sized + Serialize>(
        self,
        _: &'static str,
        _: u32,
        _: &'static str,
        _: &T,
    ) -> Result<(), UnitOnly> {
        Err(unsupported("newtype variant"))
    }
    fn serialize_seq(self, _: Option<usize>) -> Result<Self::SerializeSeq, UnitOnly> {
        Err(unsupported("seq"))
    }
    fn serialize_tuple(self, _: usize) -> Result<Self::SerializeTuple, UnitOnly> {
        Err(unsupported("tuple"))
    }
    fn serialize_tuple_struct(
        self,
        _: &'static str,
        _: usize,
    ) -> Result<Self::SerializeTupleStruct, UnitOnly> {
        Err(unsupported("tuple struct"))
    }
    fn serialize_tuple_variant(
        self,
        _: &'static str,
        _: u32,
        _: &'static str,
        _: usize,
    ) -> Result<Self::SerializeTupleVariant, UnitOnly> {
        Err(unsupported("tuple variant"))
    }
    fn serialize_map(self, _: Option<usize>) -> Result<Self::SerializeMap, UnitOnly> {
        Err(unsupported("map"))
    }
    fn serialize_struct(
        self,
        _: &'static str,
        _: usize,
    ) -> Result<Self::SerializeStruct, UnitOnly> {
        Err(unsupported("struct"))
    }
    fn serialize_struct_variant(
        self,
        _: &'static str,
        _: u32,
        _: &'static str,
        _: usize,
    ) -> Result<Self::SerializeStructVariant, UnitOnly> {
        Err(unsupported("struct variant"))
    }
}

fn kind_of(issue: &Issue) -> String {
    let mut names = VariantNames::default();
    issue
        .kind
        .serialize(&mut names)
        .expect("IssueKind serialization");
    assert_eq!(names.0.len(), 1, "exactly one variant name");
    names.0[0].to_owned()
}

fn well_taps(issues: &[Issue]) -> Vec<&Issue> {
    issues
        .iter()
        .filter(|issue| kind_of(issue) == "FloatingWellTap")
        .collect()
}

#[test]
fn floating_well_tap_is_reported_for_an_untied_strap() {
    let issues = run(TAP);
    assert_eq!(issues.len(), 1, "unexpected issues: {issues:?}");
    let issue = &issues[0];
    assert_eq!(kind_of(issue), "FloatingWellTap");
    assert_eq!(issue.severity, Severity::Error);
    assert_eq!(issue.cell, "chip");
    assert_eq!(issue.device.as_deref(), Some("mt0"));
    assert_eq!(issue.pin.as_deref(), Some("B"));
    assert_eq!(issue.net.as_deref(), Some("nw"));
    assert!(issue.rails.is_empty(), "rails must stay empty");
    assert!(
        issue.message.contains("mt0") && issue.message.contains("nw"),
        "message should name the device and net: {:?}",
        issue.message
    );
    assert!(issue.location.is_none(), "spice decks carry no location");
}

#[test]
fn rail_tied_well_tap_and_plain_cells_are_not_reported() {
    let clean = "\
.subckt chip a vdd vss
mp0 y a vdd vdd pmos w=1u l=0.5u
mn0 y a vss vss nmos w=1u l=0.5u
mt1 vdd vdd vdd vdd pmos w=1u l=0.5u
.ends
";
    let issues = run(clean);
    assert!(
        well_taps(&issues).is_empty(),
        "false positive on a rail-tied tap: {issues:?}"
    );
    assert!(issues.is_empty(), "clean deck must stay clean: {issues:?}");
}

#[test]
fn opposite_rail_tap_is_wrong_bulk_rail_not_floating_well_tap() {
    let deck = "\
.subckt chip a vdd vss
mp0 y a vdd vdd pmos w=1u l=0.5u
mn0 y a vss vss nmos w=1u l=0.5u
mn1 vdd vdd vdd vdd nmos w=1u l=0.5u
.ends
";
    let issues = run(deck);
    assert_eq!(issues.len(), 1, "unexpected issues: {issues:?}");
    assert_eq!(kind_of(&issues[0]), "WrongBulkRail");
    assert_eq!(issues[0].device.as_deref(), Some("mn1"));
    assert_eq!(issues[0].rails, vec!["vdd"]);
}

#[test]
fn non_tap_floating_bulk_is_not_floating_well_tap() {
    let deck = "\
.subckt chip a vdd vss
mp0 y a vdd vdd pmos w=1u l=0.5u
mn0 y a vss vss nmos w=1u l=0.5u
mn1 z a vss nw2 nmos w=1u l=0.5u
.ends
";
    let issues = run(deck);
    assert!(
        well_taps(&issues).is_empty(),
        "gate is not tied to the bulk, no tap: {issues:?}"
    );
    let bulk = issues
        .iter()
        .find(|issue| kind_of(issue) == "FloatingBulk")
        .expect("FloatingBulk behaviour must be preserved");
    assert_eq!(bulk.device.as_deref(), Some("mn1"));
    assert_eq!(bulk.net.as_deref(), Some("nw2"));
}

#[test]
fn floating_well_tap_serializes_like_the_existing_kinds() {
    let issues = run(TAP);
    let tap = well_taps(&issues)
        .into_iter()
        .next()
        .expect("floating well tap issue");
    assert_eq!(kind_of(tap), "FloatingWellTap");
    let mut names = VariantNames::default();
    IssueKind::FloatingMosGate
        .serialize(&mut names)
        .expect("IssueKind serialization");
    assert_eq!(
        names.0,
        ["FloatingMosGate"],
        "IssueKind must keep its default variant-name serialization (no rename_all)"
    );
}
