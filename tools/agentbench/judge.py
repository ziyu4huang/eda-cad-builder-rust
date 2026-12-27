#!/usr/bin/env python3
"""tools/agentbench/judge.py — receipt-driven judge shared by every flow taskpack.

    judge.py --run <flow output dir> --expect <expect.json> [--config <design.json>]
              [--suite vendor/src/rusteda/examples/first-chip] [--result <result.json>]

Reads flow-receipt.json + steps/*.receipt.json + artifacts/prepare_inputs/*.sdc and the
design.json the run used, derives typed metrics, checks them against `expect.json`, writes
result.json and exits 0 iff every check passed (verdict PASS). Never trusts the agent's own
report; never executes anything the agent wrote (docs/self-loop.md, Loop B).

expect.json (all keys optional; defaults = the first-chip positive contract):
  pdk                      "ihp" | "sky130" — key into the suite expected.json `processes`
                           (gives disabled_endpoints = the per-PDK unconstrained_endpoints)
  coverage                 dict — exact match of manufacturability.metrics (default 17/17 clean)
  expect_failure           true  -> flow must have failed (negative controls)
  error_code               expected receipt.error.code (null -> must be null)
  stages_exact             receipt step order == suite expected.json steps (default true)
  corners_met              tt/ss/ff verdict passed + drv_status met (default true)
  corner_metrics           {"ss": {"drv_status": "violated", "max_transition_violating": 4}} exact
  required_steps           {"sim": {"verdict": "passed", "metrics": {"assertions_failed": 0}}} — optional
                           steps that must be present, completed and whose evidence must match
  sdc_period_ns            every create_clock -period in prepare_inputs/design.sdc must equal
  config_period_consistent design.json clock_period_ns must equal every design.sdc period (F1
                           guard, upstream lab-emi/RustEDA#7) — default true when both present
  drc_clean / drc_min_rules  drc_main status clean / rules_evaluated >= n (default true / 1)
  lvs_pass                 status pass and mismatches 0 (default true)
  lec_equivalent           lec + lec_routed status "equivalent" (default true)
  gds_nonempty             design.gds > 0 bytes and sha256 == export_gds receipt record

result.json: verdict, score ("passed/total"), score_metric, score_value (routed wirelength µm,
lower is better), reasons (typed ids), metrics, norm_sha256 (receipt digest with timings,
rss, cache keys and host paths removed — comparable across hosts and runs).
"""
import argparse, hashlib, json, os, re, sys

CORNERS = ("tt", "ss", "ff")
VOLATILE_KEYS = {"elapsed_seconds", "peak_rss_kib", "recipe_key", "cache_key", "receipt",
                 "command", "output", "started_at", "finished_at", "timestamp"}


def fail(reasons, rid, detail=None):
    reasons.append(rid if detail is None else f"{rid}: {detail}")


def load(path):
    with open(path) as f:
        return json.load(f)


def sdc_periods(path):
    """create_clock -period values (ns) in an SDC file; None if unreadable."""
    try:
        text = open(path).read()
    except OSError:
        return None
    periods = [float(m) for m in re.findall(r"create_clock\b[^;\n]*-period\s+([0-9.]+)", text)]
    return periods


def normalize(obj, roots):
    """Drop volatile keys; rewrite host paths under `roots` (longest first) to placeholders."""
    if isinstance(obj, dict):
        return {normalize(k, roots): normalize(v, roots) for k, v in sorted(obj.items()) if k not in VOLATILE_KEYS}
    if isinstance(obj, list):
        return [normalize(v, roots) for v in obj]
    if isinstance(obj, str):
        for placeholder, prefix in roots:
            if obj.startswith(prefix):
                return placeholder + obj[len(prefix):]
        return obj
    return obj


def norm_digest(run_dir, repo_root, work_root, pdk_root):
    """Outcome digest: stage order, per-step status + evidence (verdict/metrics/error), coverage and
    the GDS sha256 — with timings, rss, cache keys, process logs and host paths excluded.

    Why not hash every artifact: the companions' intermediate reports embed hashes of
    `workspace` directories that differ per run (upstream's own first-chip.json shows a different
    raw_sha256 per run for the same cold design), while the GDS, mapped.v, routed.v and every
    evidence metric are byte-identical across runs. Measured 2026-12-27 on two identical runs."""
    h = hashlib.sha256()
    roots = [("<RUN>", run_dir + os.sep), ("<WORK>", work_root + os.sep), ("<PDK>", pdk_root + os.sep),
             ("<REPO>", repo_root + os.sep)]
    roots.sort(key=lambda r: -len(r[1]))
    fr = load(os.path.join(run_dir, "flow-receipt.json"))
    gds = os.path.join(run_dir, "artifacts", "export_gds", "design.gds")
    outcome = {
        "stages": [s.get("step") for s in fr.get("steps", [])],
        "steps": {s["step"]: {"status": s.get("status"), "evidence": s.get("evidence")}
                  for s in (load(os.path.join(run_dir, "steps", n)) for n in sorted(os.listdir(os.path.join(run_dir, "steps")))
                            if n.endswith(".receipt.json"))},
        "coverage": (fr.get("manufacturability") or {}).get("metrics"),
        "error": fr.get("error"),
        "gds_sha256": hashlib.sha256(open(gds, "rb").read()).hexdigest() if os.path.exists(gds) else None,
    }
    h.update(json.dumps(normalize(outcome, roots), sort_keys=True, separators=(",", ":")).encode())
    return h.hexdigest()[:16]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--run", required=True)
    ap.add_argument("--expect", required=True)
    ap.add_argument("--config", help="design.json the run used (default <workdir of run>/design.json)")
    ap.add_argument("--suite", default=None, help="first-chip example dir (default: $REPO_ROOT/vendor/src/rusteda/examples/first-chip)")
    ap.add_argument("--result", default=None)
    a = ap.parse_args()

    repo_root = os.environ.get("REPO_ROOT") or os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    suite = a.suite or os.path.join(repo_root, "vendor", "src", "rusteda", "examples", "first-chip")
    exp = load(a.expect)
    pdk = exp.get("pdk", "ihp")
    run = os.path.abspath(a.run)
    work = os.path.dirname(run)
    result = {"verdict": "FAIL", "score": "0/0", "score_metric": "total_routed_wirelength_um",
              "score_value": None, "reasons": [], "metrics": {}}
    reasons = result["reasons"]
    m = result["metrics"]

    def emit(code=1):
        result["verdict"] = "PASS" if code == 0 else "FAIL"
        out = a.result or os.path.join(work, "result.json")
        with open(out, "w") as f:
            json.dump(result, f, indent=1, sort_keys=True)
        print(json.dumps({k: result[k] for k in ("verdict", "score", "score_value", "reasons")}))
        sys.exit(code)

    # --- receipts ---------------------------------------------------------------------------
    fr_path = os.path.join(run, "flow-receipt.json")
    if not os.path.exists(fr_path):
        fail(reasons, "NO_RECEIPT", fr_path)
        return emit()
    fr = load(fr_path)
    steps = {}
    sdir = os.path.join(run, "steps")
    if os.path.isdir(sdir):
        for name in os.listdir(sdir):
            if name.endswith(".receipt.json"):
                d = load(os.path.join(sdir, name))
                steps[d.get("step", name)] = d
    m["ok"] = bool(fr.get("ok"))
    m["error"] = (fr.get("error") or {}).get("code") if isinstance(fr.get("error"), dict) else fr.get("error")
    m["stages"] = [s.get("step") for s in fr.get("steps", [])]
    cov = (fr.get("manufacturability") or {}).get("metrics") or {}
    m["coverage"] = {k: cov.get(k) for k in ("total", "passed", "partial", "skipped", "failed_or_blocked", "missing")}
    result["score"] = f"{cov.get('passed', 0)}/{cov.get('total', 0)}"

    expect_failure = bool(exp.get("expect_failure", False))
    if expect_failure:
        if m["ok"]:
            fail(reasons, "UNEXPECTED_PASS", "negative control did not fail")
    else:
        if not m["ok"]:
            fail(reasons, "FLOW_FAILED", m["error"])
        if exp.get("coverage", {"total": 17, "passed": 17, "partial": 0, "skipped": 0, "failed_or_blocked": 0}) != \
                {k: cov.get(k) for k in exp.get("coverage", {"total": 17, "passed": 17, "partial": 0, "skipped": 0, "failed_or_blocked": 0})}:
            fail(reasons, "COVERAGE_INCOMPLETE", m["coverage"])
    want_err = exp.get("error_code", "DESIGN_FLOW_FAILED" if expect_failure else None)
    if m["error"] != want_err:
        fail(reasons, "ERROR_CODE", f"got {m['error']!r} want {want_err!r}")

    # --- stage sequence (first-chip expected.json) --------------------------------------------
    suite_exp = load(os.path.join(suite, "expected.json"))
    if exp.get("stages_exact", True) and m["stages"] != suite_exp["steps"]:
        missing = [s for s in suite_exp["steps"] if s not in m["stages"]]
        extra = [s for s in m["stages"] if s not in suite_exp["steps"] and s not in (exp.get("required_steps") or {})]
        if missing or extra:
            fail(reasons, "STAGE_SEQUENCE", f"missing={missing} extra={extra}")
        else:   # same order as the suite once the declared optional steps are removed
            trimmed = [s for s in m["stages"] if s in suite_exp["steps"]]
            if trimmed != suite_exp["steps"]:
                fail(reasons, "STAGE_SEQUENCE", "optional steps break the suite order")

    # --- clock period: the F1 guard (upstream #7) ----------------------------------------------
    cfg_path = a.config or os.path.join(work, "design.json")
    design_sdc = os.path.join(run, "artifacts", "prepare_inputs", "design.sdc")
    periods = sdc_periods(design_sdc)
    m["sdc_period_ns"] = periods
    m["cts_sdc_period_ns"] = sdc_periods(os.path.join(run, "artifacts", "prepare_inputs", "cts.sdc"))
    cfg_period = None
    if os.path.exists(cfg_path):
        cfg_period = load(cfg_path).get("clock_period_ns")
    m["config_clock_period_ns"] = cfg_period
    if periods is None:
        fail(reasons, "SDC_PARSE", design_sdc)
    else:
        want = exp.get("sdc_period_ns")
        if want is not None and (not periods or any(abs(p - want) > 1e-9 for p in periods)):
            fail(reasons, "SDC_PERIOD_MISMATCH", f"sdc={periods} want={want}")
        if exp.get("config_period_consistent", True) and cfg_period is not None and periods \
                and any(abs(p - cfg_period) > 1e-9 for p in periods):
            fail(reasons, "SDC_PERIOD_MISMATCH",
                 f"design.json clock_period_ns={cfg_period} but design.sdc periods={periods} "
                 f"(F1: the user SDC wins; set both or neither)")

    # --- STA corners ---------------------------------------------------------------------------
    sta = (steps.get("sta", {}).get("evidence") or {}).get("metrics") or {}
    m["corners"] = {}
    disabled = suite_exp["processes"][pdk]["disabled_endpoints"]
    for c in CORNERS:
        v = sta.get(c) or {}
        cm = v.get("metrics") or {}
        m["corners"][c] = {k: cm.get(k) for k in ("drv_status", "wns_ns", "worst_setup_slack_ns", "worst_hold_slack_ns",
                                                   "violating_endpoints", "max_transition_violating", "hold_violating_endpoints",
                                                   "constrained_endpoints", "unconstrained_endpoints")}
        m["corners"][c]["verdict"] = v.get("verdict")
        if exp.get("corners_met", not expect_failure):
            if v.get("verdict") != "passed" or cm.get("drv_status") != "met":
                fail(reasons, "STA_DRV_VIOLATED", f"{c} verdict={v.get('verdict')} drv={cm.get('drv_status')}")
        want_uncon = exp.get("unconstrained_endpoints", disabled)
        if want_uncon != "any" and cm.get("unconstrained_endpoints") != want_uncon:
            fail(reasons, "STA_UNCONSTRAINED", f"{c} unconstrained={cm.get('unconstrained_endpoints')} want {want_uncon}")
    for c, want in (exp.get("corner_metrics") or {}).items():
        got = m["corners"].get(c, {})
        for k, wv in want.items():
            if got.get(k) != wv:
                fail(reasons, "CORNER_METRIC", f"{c}.{k}={got.get(k)!r} want {wv!r}")

    # --- physical oracles -----------------------------------------------------------------------
    def ev(step):
        return (steps.get(step, {}).get("evidence") or {}).get("metrics") or {}
    for step, want in (exp.get("required_steps") or {}).items():
        s = steps.get(step)
        m[f"step_{step}"] = {"status": s.get("status") if s else None, "evidence": (s or {}).get("evidence")}
        if not s or s.get("status") not in ("completed", "cached"):
            fail(reasons, "STEP_MISSING_OR_FAILED", f"{step} status={m['step_' + step]['status']}")
            continue
        e = s.get("evidence") or {}
        if want.get("verdict") and e.get("verdict") != want["verdict"]:
            fail(reasons, "STEP_VERDICT", f"{step} verdict={e.get('verdict')} want {want['verdict']}")
        for k, wv in (want.get("metrics") or {}).items():
            if (e.get("metrics") or {}).get(k) != wv:
                fail(reasons, "STEP_METRIC", f"{step}.{k}={(e.get('metrics') or {}).get(k)!r} want {wv!r}")
    wl = ev("report_wirelength")
    m["wirelength_um"] = {"routed": wl.get("total_routed_wirelength_um"), "hpwl": wl.get("total_hpwl_um"), "vias": wl.get("total_vias")}
    m["drc_main"] = {k: ev("drc_main").get(k) for k in ("status", "rules_evaluated", "total_violations")}
    m["drc_antenna"] = {k: ev("drc_antenna").get(k) for k in ("status", "rules_evaluated", "total_violations")}
    m["lvs"] = {k: ev("lvs").get(k) for k in ("status", "mismatches", "devices_layout", "devices_schematic")}
    m["lec"] = {s: ev(s).get("status") for s in ("lec", "lec_routed")}
    if not expect_failure:
        if exp.get("drc_clean", True) and m["drc_main"]["status"] != "clean":
            fail(reasons, "DRC_NOT_CLEAN", m["drc_main"])
        if exp.get("drc_clean", True) and (m["drc_main"]["rules_evaluated"] or 0) < exp.get("drc_min_rules", 1):
            fail(reasons, "DRC_NO_RULES", m["drc_main"])
        if exp.get("lvs_pass", True) and (m["lvs"]["status"] != "pass" or m["lvs"]["mismatches"] != 0):
            fail(reasons, "LVS_MISMATCH", m["lvs"])
        if exp.get("lec_equivalent", True) and any(m["lec"][s] != "equivalent" for s in ("lec", "lec_routed")):
            fail(reasons, "LEC_NOT_EQUIVALENT", m["lec"])
    gds = os.path.join(run, "artifacts", "export_gds", "design.gds")
    gds_ok = os.path.exists(gds) and os.path.getsize(gds) > 0
    if gds_ok:
        rec = (steps.get("export_gds", {}).get("outputs") or {})
        digest = hashlib.sha256(open(gds, "rb").read()).hexdigest()
        bound = any(v.get("sha256") == digest for v in rec.values())
        m["gds"] = {"bytes": os.path.getsize(gds), "sha256": digest, "bound": bound}
        if exp.get("gds_nonempty", True) and not bound:
            fail(reasons, "GDS_UNBOUND", "sha256 not recorded by export_gds receipt")
    elif exp.get("gds_nonempty", True) and not expect_failure:
        fail(reasons, "GDS_MISSING", gds)
    if not expect_failure and (wl.get("total_routed_wirelength_um") or 0) <= 0:
        fail(reasons, "WIRELENGTH_ZERO")

    if not reasons:
        result["score_value"] = wl.get("total_routed_wirelength_um")
    result["norm_sha256"] = norm_digest(run, repo_root, work, os.environ.get("PDK_ROOT", "/"))
    m["norm_sha256"] = result["norm_sha256"]
    return emit(0 if not reasons else 1)


if __name__ == "__main__":
    main()
