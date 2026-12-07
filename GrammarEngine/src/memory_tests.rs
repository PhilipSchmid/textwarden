use harper_core::{linting::LintGroup, spell::FstDictionary, Dialect, Document};
use serde::Deserialize;
use std::{hint::black_box, mem::MaybeUninit};

#[derive(Deserialize)]
struct Fixture {
    language: String,
    input: Option<String>,
    clean: String,
}

fn footprint() -> (u64, u64) {
    let mut info = MaybeUninit::<libc::rusage_info_v4>::uninit();
    // The V4 selector writes exactly one rusage_info_v4 into this buffer.
    let status = unsafe {
        libc::proc_pid_rusage(
            libc::getpid(),
            libc::RUSAGE_INFO_V4,
            info.as_mut_ptr().cast(),
        )
    };
    assert_eq!(status, 0, "{}", std::io::Error::last_os_error());
    let info = unsafe { info.assume_init() };
    (info.ri_phys_footprint, info.ri_lifetime_max_phys_footprint)
}

#[test]
#[ignore = "Run make harper-memory for a fresh process per configuration"]
fn isolated_harper() {
    let mode = std::env::var("HARPER_MEMORY_MODE").expect("Run make harper-memory");
    let cases: Vec<Fixture> =
        serde_json::from_str(include_str!("../../Tests/Fixtures/grammar-comparison.json")).unwrap();
    let texts: Vec<_> = cases
        .into_iter()
        .filter(|f| f.language == "en-US")
        .flat_map(|f| f.input.into_iter().chain([f.clean]))
        .collect();
    assert!(!texts.is_empty());
    let mut samples = Vec::with_capacity(texts.len());
    let baseline = footprint().0;
    let mut stock = (mode == "stock")
        .then(|| LintGroup::new_curated(FstDictionary::curated(), Dialect::American));
    let mut findings = 0;
    for pass in 0..2 {
        for text in &texts {
            match mode.as_str() {
                "control" => {
                    black_box(text);
                }
                "stock" => {
                    let doc = Document::new_markdown_default_curated(text);
                    findings += stock
                        .as_mut()
                        .unwrap()
                        .organized_lints(&doc)
                        .into_values()
                        .flatten()
                        .count();
                }
                "lists-off" | "defaults" => {
                    let lists = mode == "defaults";
                    findings += crate::analyzer::analyze_text(
                        text,
                        "American",
                        lists,
                        lists,
                        lists,
                        lists,
                        lists,
                        lists,
                        false,
                        vec![],
                        true,
                        true,
                        true,
                        true,
                        true,
                    )
                    .errors
                    .len();
                }
                _ => panic!("Unknown mode {mode}"),
            }
            if pass == 1 {
                samples.push(footprint().0);
            }
        }
    }
    let peak = footprint().1;
    assert_eq!(findings == 0, mode == "control");
    samples.sort_unstable();
    let warm = samples[(samples.len() - 1) / 2];
    let mb = |bytes: u64| bytes as f64 / 1e6;
    println!("HARPER-MEMORY {mode} | baseline {:.2} MB | warm {:.2} MB | added {:.2} MB | lifetime peak {:.2} MB | n={} | findings={findings}",
        mb(baseline), mb(warm), mb(warm) - mb(baseline), mb(peak), samples.len());
}
