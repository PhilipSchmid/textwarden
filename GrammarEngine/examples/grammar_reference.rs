//! Untimed reference edits from the pinned Harper, before TextWarden's dictionary or filters.
use harper_core::{linting::LintGroup, spell::FstDictionary, Dialect, Document};
use serde::Deserialize;
use std::{collections::BTreeMap, error::Error, io};

#[derive(Deserialize)]
struct Fixture {
    language: String,
    input: Option<String>,
    clean: String,
}

fn main() -> Result<(), Box<dyn Error>> {
    let corpus: Vec<Fixture> =
        serde_json::from_str(include_str!("../../Tests/Fixtures/grammar-comparison.json"))?;
    let mut linter = LintGroup::new_curated(FstDictionary::curated(), Dialect::American);
    let mut reference = BTreeMap::new();
    for fixture in corpus.iter().filter(|fixture| fixture.language == "en-US") {
        for text in fixture.input.iter().chain([&fixture.clean]) {
            let document = Document::new_markdown_default_curated(text);
            let mut findings = Vec::new();
            for lint in linter.organized_lints(&document).into_values().flatten() {
                let mut edits = Vec::new();
                for suggestion in lint.suggestions {
                    let mut edited = document.get_source().to_vec();
                    suggestion.apply(lint.span, &mut edited);
                    edits.push(edited.into_iter().collect::<String>());
                }
                findings.push(edits);
            }
            reference.insert(text, findings);
        }
    }
    serde_json::to_writer(io::stdout().lock(), &reference)?;
    Ok(())
}
