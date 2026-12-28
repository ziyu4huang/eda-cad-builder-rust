//! Hidden tests for the `AsyncStuckAsserted` defect class.
//!
//! Compiles against the seed crate: only the pre-existing public API
//! (`read_netlist`, `plant`, `DefectClass::ALL`) is referenced; the new class is
//! named through a string check on `DefectClass::ALL`'s debug form so the seed
//! fails at runtime, not at compile time.

use rusteda_formats::liberty::Library;
use rusteda_formats::verilog::write::NlRef;
use rustsys_defects::{DefectClass, plant, read_netlist};

const LIB: &str = "\
library (pack) {
  delay_model : table_lookup;
  time_unit : \"1ns\";
  voltage_unit : \"1V\";
  capacitive_load_unit (1, pf);
  cell (inv_x1) {
    area : 1.0;
    pin (A) { direction : input; capacitance : 0.001; }
    pin (Y) { direction : output; function : \"!A\"; }
  }
  cell (dffr_x1) {
    area : 6.0;
    ff (IQ, IQN) { next_state : \"D\"; clocked_on : \"CK\"; clear : \"!RN\"; }
    pin (D) { direction : input; capacitance : 0.001; }
    pin (CK) { direction : input; capacitance : 0.001; clock : true; }
    pin (RN) { direction : input; capacitance : 0.001; }
    pin (Q) { direction : output; function : \"IQ\"; }
  }
  cell (dffs_x1) {
    area : 6.0;
    ff (IQ, IQN) { next_state : \"D\"; clocked_on : \"CK\"; preset : \"!SN\"; }
    pin (D) { direction : input; capacitance : 0.001; }
    pin (CK) { direction : input; capacitance : 0.001; clock : true; }
    pin (SN) { direction : input; capacitance : 0.001; }
    pin (Q) { direction : output; function : \"IQ\"; }
  }
  cell (dffrp_x1) {
    area : 6.0;
    ff (IQ, IQN) { next_state : \"D\"; clocked_on : \"CK\"; clear : \"R\"; }
    pin (D) { direction : input; capacitance : 0.001; }
    pin (CK) { direction : input; capacitance : 0.001; clock : true; }
    pin (R) { direction : input; capacitance : 0.001; }
    pin (Q) { direction : output; function : \"IQ\"; }
  }
}
";

fn lib() -> Library {
    rusteda_formats::liberty::read_text(LIB, "pack").expect("parse pack liberty")
}

fn conn<'a>(m: &'a rusteda_formats::verilog::write::NlModule, inst: &str, pin: &str) -> &'a NlRef {
    &m.instances
        .iter()
        .find(|i| i.name == inst)
        .expect("instance present")
        .conns
        .iter()
        .find(|(p, _)| p == pin)
        .expect("pin connected")
        .1
}

fn class() -> DefectClass {
    // Resolve the new variant through `ALL` by debug name so this test still
    // compiles against the seed (which has no such variant) and fails at
    // runtime instead of at compile time.
    DefectClass::ALL
        .iter()
        .copied()
        .find(|c| format!("{c:?}") == "AsyncStuckAsserted")
        .expect("AsyncStuckAsserted must be a DefectClass in ALL")
}

#[test]
fn all_lists_the_new_class_once() {
    let names: Vec<String> = DefectClass::ALL.iter().map(|c| format!("{c:?}")).collect();
    assert_eq!(
        names.iter().filter(|n| n.as_str() == "AsyncStuckAsserted").count(),
        1,
        "AsyncStuckAsserted must appear exactly once in ALL: {names:?}"
    );
    assert_eq!(DefectClass::ALL.len(), 12);
    let _ = class();
}

#[test]
fn active_low_clear_is_tied_to_zero() {
    let nl = read_netlist(
        "module m(input wire clk, input wire d, input wire rst_n, output wire q);\n  \
         dffr_x1 u0 (.D(d), .CK(clk), .RN(rst_n), .Q(q));\nendmodule\n",
    )
    .unwrap();
    let bad = plant(&nl, &lib(), class(), 1).expect("a clear flip-flop to stick");
    assert_eq!(*conn(&bad, "u0", "RN"), NlRef::Const(false));
    assert_eq!(*conn(&bad, "u0", "D"), NlRef::Net("d".into()));
    assert_eq!(*conn(&bad, "u0", "CK"), NlRef::Net("clk".into()));
    assert_eq!(*conn(&bad, "u0", "Q"), NlRef::Net("q".into()));
    assert_eq!(bad.instances.len(), 1);
    // The input module is not mutated.
    assert_eq!(*conn(&nl, "u0", "RN"), NlRef::Net("rst_n".into()));
}

#[test]
fn active_low_preset_is_tied_to_zero() {
    let nl = read_netlist(
        "module m(input wire clk, input wire d, input wire set_n, output wire q);\n  \
         dffs_x1 u0 (.D(d), .CK(clk), .SN(set_n), .Q(q));\nendmodule\n",
    )
    .unwrap();
    let bad = plant(&nl, &lib(), class(), 1).expect("a preset flip-flop to stick");
    assert_eq!(*conn(&bad, "u0", "SN"), NlRef::Const(false));
}

#[test]
fn active_high_clear_is_tied_to_one() {
    let nl = read_netlist(
        "module m(input wire clk, input wire d, input wire rst, output wire q);\n  \
         dffrp_x1 u0 (.D(d), .CK(clk), .R(rst), .Q(q));\nendmodule\n",
    )
    .unwrap();
    let bad = plant(&nl, &lib(), class(), 1).expect("an active-high clear to stick");
    assert_eq!(*conn(&bad, "u0", "R"), NlRef::Const(true));
}

#[test]
fn already_stuck_site_is_skipped_for_the_next_instance() {
    let nl = read_netlist(
        "module m(input wire clk, input wire d, input wire rst_n, output wire q, output wire q2);\n  \
         dffr_x1 u0 (.D(d), .CK(clk), .RN(1'b0), .Q(q));\n  \
         dffr_x1 u1 (.D(d), .CK(clk), .RN(rst_n), .Q(q2));\nendmodule\n",
    )
    .unwrap();
    let bad = plant(&nl, &lib(), class(), 1).expect("second instance to stick");
    assert_eq!(*conn(&bad, "u0", "RN"), NlRef::Const(false));
    assert_eq!(*conn(&bad, "u1", "RN"), NlRef::Const(false));
    assert_eq!(bad.instances.len(), 2);
}

#[test]
fn no_sequential_async_site_returns_none() {
    let nl = read_netlist(
        "module m(input wire a, output wire y);\n  \
         inv_x1 u0 (.A(a), .Y(y));\nendmodule\n",
    )
    .unwrap();
    assert!(plant(&nl, &lib(), class(), 1).is_none());
}
