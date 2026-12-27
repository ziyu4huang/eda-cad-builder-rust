//! `studio-demo <scratch-dir> [hier|flat]` — writes the counter demo workspace (the same
//! fixture the upstream studio tests use) and prints its path for `rusteda studio`.
#![allow(dead_code)]
mod fixture;

fn main() {
    let hier = !std::env::args().nth(2).map_or(false, |a| a == "flat");
    let root = fixture::scratch(if hier { "demo-hier" } else { "demo-flat" });
    fixture::design_workspace(&root, hier);
    println!("{}", root.display());
}
