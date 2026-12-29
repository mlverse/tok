# From https://github.com/yutannihilation/string2path/blob/main/update_authors.R
# Copyright Hiroaki Yutani
# License: MIT

rlang::check_installed("RcppTOML")
rlang::check_installed("stringr")

library(RcppTOML)

## Update inst/AUTHORS

VENDOR_PATH <- "src/rust/vendor"
manifests <- list.files(VENDOR_PATH, pattern = "^Cargo\\.toml$", recursive = TRUE)
stopifnot(length(manifests) > 0L)

l <- lapply(manifests, \(x) RcppTOML::parseTOML(file.path(VENDOR_PATH, x))$package)

names <- vapply(l, \(x) x[["name"]], FUN.VALUE = character(1L))
versions <- vapply(l, \(x) x[["version"]], FUN.VALUE = character(1L))

authors <- vapply(l, \(x) {
  # Remove email addresses
  authors <- stringr::str_remove(x[["authors"]], "\\s+<.+>")
  paste(authors, collapse = ", ")
}, FUN.VALUE = character(1L))

licenses <- vapply(l, \(x) x[["license"]], FUN.VALUE = character(1L))

dir.create("inst", showWarnings = FALSE)

cat("The authors of the dependency Rust crates:

", file = "inst/AUTHORS")

authors_flattened <- vapply(stringr::str_split(authors, ",\\s+"), \(x) {
  paste(x, collapse = "\n  ")
}, FUN.VALUE = character(1L))

cat(paste(
  names, " (version ", versions, "):",
  ifelse(nzchar(authors), paste0("\n  ", authors_flattened), ""),
  "\n",
  sep = "",
  collapse = "\n"
), file = "inst/AUTHORS", append = TRUE)

## Update LICENSE.note

cat("This package bundles Rust dependencies in src/rust/vendor.tar.xz.
The authors and licenses below come from each crate's Cargo.toml.

===============================

", file = "LICENSE.note")

cat(paste(
  "Name:    ", names,    "\n",
  "Files:   vendor/", dirname(manifests), "/*\n",
  "Authors:", ifelse(nzchar(authors), paste0(" ", authors), ""), "\n",
  "License: ", licenses, "\n",
  sep = "",
  collapse = "\n------------------------------\n\n"
), file = "LICENSE.note", append = TRUE)
