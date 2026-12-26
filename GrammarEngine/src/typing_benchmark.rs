use harper_core::{linting::LintGroup, spell::FstDictionary, Dialect, Document};
use std::{hint::black_box, time::Instant};

/// Run in Release with `cargo test --release typing_cache -- --ignored --nocapture`.
#[test]
#[ignore = "manual timing benchmark"]
fn typing_cache() {
    let dictionary = FstDictionary::curated();
    let words = [
        "today",
        "tomorrow",
        "soon",
        "now",
        "again",
        "carefully",
        "quietly",
        "together",
        "outside",
        "inside",
        "later",
        "early",
        "weekly",
        "daily",
        "nightly",
        "briefly",
        "slowly",
        "quickly",
        "happily",
        "patiently",
        "clearly",
        "kindly",
        "closely",
        "thoroughly",
        "regularly",
        "often",
        "sometimes",
        "always",
        "frequently",
        "finally",
    ];
    let inputs: Vec<String> = words
        .iter()
        .map(|word| {
            format!("This sentnce contains a spelling mistke. We are reviewing the report {word}.")
        })
        .collect();
    let run = |linter: &mut LintGroup, text: &str| {
        let document = Document::new_markdown_default_curated(text);
        black_box(linter.organized_lints(&document));
    };
    let start = Instant::now();
    let mut warm = LintGroup::new_curated(dictionary.clone(), Dialect::American);
    run(&mut warm, &inputs[0]);
    let first = start.elapsed();
    let start = Instant::now();
    for text in &inputs[1..] {
        run(&mut warm, text);
    }
    let reused = start.elapsed();
    let start = Instant::now();
    for text in &inputs[1..] {
        let mut fresh = LintGroup::new_curated(dictionary.clone(), Dialect::American);
        run(&mut fresh, text);
    }
    let cold = start.elapsed();
    println!(
        "first={first:?} subsequent_reused_mean={:?} subsequent_fresh_mean={:?} n={}",
        reused / 29,
        cold / 29,
        inputs.len() - 1
    );
}
