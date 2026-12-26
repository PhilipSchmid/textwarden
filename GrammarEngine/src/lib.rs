// Grammar Engine - Core library for grammar checking using Harper
//
// This library provides FFI-safe interfaces for Swift integration.

pub mod analyzer;
pub mod bridge;
pub mod language_filter;
#[cfg(all(test, target_os = "macos"))]
mod memory_tests;
pub mod slang_dict;
pub mod swift_logger;

#[cfg(test)]
mod typing_benchmark;
