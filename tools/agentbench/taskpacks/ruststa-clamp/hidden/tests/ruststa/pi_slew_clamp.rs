//! Hidden tests for the extrapolated-slew clamp in the pi-load driver rule
//! (STA-REQ-0109, docs/user/sta/README.md: extrapolated output slews below
//! 0.0 are clamped to 0.0; extrapolated delays are not clamped).
//!
//! Only the pre-existing public API (`pi_drive`) is used, so these tests
//! compile against the seed and fail at runtime there.

use rusteda_compute::rc::{Pi, Thresholds};
use ruststa::engine::delay::driver::pi_drive;

fn trips() -> Thresholds {
    Thresholds {
        lower: 0.2,
        upper: 0.8,
        input: 0.5,
        output: 0.5,
        derate: 1.0,
    }
}

#[test]
fn negative_extrapolated_slew_is_clamped_to_zero_for_a_lumped_pi() {
    // Delay slope 10 ns/pF; the transition law extrapolates below zero at
    // the total load (0.004 pF): -0.05 + 1 * 0.004 = -0.046 ns.
    let eval = |c: f64| (0.06 + 10.0 * c, -0.05 + 1.0 * c);
    let pi = Pi {
        near: 0.001,
        far: 0.003,
        resistance: 0.001,
    };
    let r = pi_drive(pi, trips(), eval).expect("negative slew must clamp, not error");
    assert_eq!(r.slew, 0.0, "extrapolated slew must clamp to 0.0");
    assert_eq!(r.delay, eval(0.004).0, "delay must stay unclamped");
    assert_eq!(r.capacitance, 0.004);
    assert_eq!(r.drive, None);
}

#[test]
fn negative_extrapolated_slew_is_clamped_even_above_the_lumped_threshold() {
    let eval = |c: f64| (0.06 + 10.0 * c, -0.05 + 1.0 * c);
    let pi = Pi {
        near: 0.001,
        far: 0.003,
        resistance: 5.0,
    };
    let r = pi_drive(pi, trips(), eval).expect("negative slew must clamp, not error");
    assert_eq!(r.slew, 0.0);
    assert_eq!(r.delay, eval(0.004).0);
    assert_eq!(r.drive, None);
}

#[test]
fn zero_slew_is_accepted() {
    // Transition law hits exactly 0.0 at the total load.
    let eval = |c: f64| (0.06 + 10.0 * c, -0.004 + 1.0 * c);
    let pi = Pi {
        near: 0.001,
        far: 0.003,
        resistance: 0.001,
    };
    let r = pi_drive(pi, trips(), eval).expect("zero slew must be accepted");
    assert_eq!(r.slew, 0.0);
    assert_eq!(r.delay, eval(0.004).0);
}

#[test]
fn positive_slew_lumped_regime_is_unchanged() {
    let eval = |c: f64| (0.06 + 10.0 * c, 0.07 + 20.0 * c);
    let threshold = 1e-3 * 10.0 * std::f64::consts::LN_2;
    let pi = Pi {
        near: 0.001,
        far: 0.003,
        resistance: threshold * 0.999,
    };
    let r = pi_drive(pi, trips(), eval).unwrap();
    assert_eq!(
        (r.delay, r.slew, r.capacitance, r.drive),
        (eval(0.004).0, eval(0.004).1, 0.004, None)
    );
}

#[test]
fn positive_slew_above_the_lumped_threshold_uses_the_charge_path() {
    let eval = |c: f64| (0.06 + 10.0 * c, 0.07 + 20.0 * c);
    let threshold = 1e-3 * 10.0 * std::f64::consts::LN_2;
    let pi = Pi {
        near: 0.001,
        far: 0.003,
        resistance: threshold * 1.001,
    };
    let r = pi_drive(pi, trips(), eval).unwrap();
    assert!(r.drive.is_some(), "charge path must engage above the threshold");
    assert!(r.slew > 0.0);
    assert!((r.delay - eval(r.capacitance).0).abs() < 1e-12);
}
