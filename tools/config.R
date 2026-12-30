# Note: Any variables prefixed with `.` are used for text
# replacement in the Makevars.in and Makevars.win.in

# check the packages MSRV first
source("tools/msrv.R")

# check DEBUG and NOT_CRAN environment variables
env_debug <- Sys.getenv("DEBUG")
env_not_cran <- Sys.getenv("NOT_CRAN")

# check if the vendored zip file exists
vendor_exists <- file.exists("src/rust/vendor.tar.xz")

is_not_cran <- env_not_cran != ""
is_debug <- env_debug != ""

if (is_debug) {
  # if we have DEBUG then we set not cran to true
  # CRAN is always release build
  is_not_cran <- TRUE
  message("Creating DEBUG build.")
}

if (!is_not_cran) {
  message("Building for CRAN.")
}

# we set cran flags only if NOT_CRAN is empty and if
# the vendored crates are present.
.cran_flags <- ifelse(
  !is_not_cran && vendor_exists,
  "-j 2 --offline",
  ""
)

# when DEBUG env var is present we use `--debug` build
.profile <- ifelse(is_debug, "", "--release")
.clean_targets <- ifelse(is_debug, "", "$(TARGET_DIR)")

# We specify this target when building for webR
webr_target <- "wasm32-unknown-emscripten"

# here we check if the platform we are building for is webr
is_wasm <- identical(R.version$platform, webr_target)

# print to terminal to inform we are building for webr
if (is_wasm) {
  message("Building for WebR")
}

# we check if we are making a debug build or not
# if so, the LIBDIR environment variable becomes:
# LIBDIR = $(TARGET_DIR)/{wasm32-unknown-emscripten}/debug
# this will be used to fill out the LIBDIR env var for Makevars.in
target_libpath <- if (is_wasm) "wasm32-unknown-emscripten" else NULL
cfg <- if (is_debug) "debug" else "release"

# used to replace @LIBDIR@
.libdir <- paste(c(target_libpath, cfg), collapse = "/")

# use this to replace @TARGET@
# we specify the target _only_ on webR
# there may be use cases later where this can be adapted or expanded
.target <- ifelse(is_wasm, paste0("--target=", webr_target), "")

# add panic exports only for WASM builds
.panic_exports <- ifelse(
  is_wasm,
  "CARGO_PROFILE_DEV_PANIC=\"abort\" CARGO_PROFILE_RELEASE_PANIC=\"abort\" ",
  ""
)

# On macOS, detect the deployment target used by R's C compiler so we can
# forward it to cargo. Without this, the cc crate falls back to the SDK
# version (e.g. 15.5) which may be newer than the target R compiles with
# (e.g. 15.0), causing linker warnings.
.macosx_deployment_target_export <- ""
if (.Platform[["OS.type"]] != "windows" && Sys.info()[["sysname"]] == "Darwin") {
  mdt <- Sys.getenv("MACOSX_DEPLOYMENT_TARGET", unset = "")
  if (!nzchar(mdt)) {
    cc <- paste(
      system2(R.home("bin/R"), c("CMD", "config", "CC"), stdout = TRUE),
      system2(R.home("bin/R"), c("CMD", "config", "CFLAGS"), stdout = TRUE)
    )
    m <- regmatches(cc, regexpr("(?<=-mmacosx-version-min=)[0-9.]+", cc, perl = TRUE))
    if (length(m) > 0 && nzchar(m)) mdt <- m
  }
  if (!nzchar(mdt)) {
    # Fallback: query clang's built-in deployment target macro
    cc_cmd <- system2(R.home("bin/R"), c("CMD", "config", "CC"), stdout = TRUE)
    macro <- tryCatch(
      system(paste(cc_cmd, "-E -dM - < /dev/null 2>/dev/null | grep __ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__"), intern = TRUE),
      error = function(e) ""
    )
    ver <- regmatches(macro, regexpr("[0-9]+$", macro))
    if (length(ver) > 0 && nzchar(ver)) {
      v <- as.integer(ver)
      mdt <- paste0(v %/% 10000, ".", (v %% 10000) %/% 100)
    }
  }
  if (nzchar(mdt)) {
    message("Using MACOSX_DEPLOYMENT_TARGET=", mdt)
    .macosx_deployment_target_export <- paste0('export MACOSX_DEPLOYMENT_TARGET="', mdt, '" && ')
  }
}

# read in the Makevars.in file checking
is_windows <- .Platform[["OS.type"]] == "windows"

# Rust 1.101 uses native thread-local storage on Windows. GNU ld before
# 2.44 (including Rtools45) mislinks it, causing R to crash on first use.
.win_link_flags <- ""
if (is_windows && R.version$arch == "x86_64" &&
    utils::compareVersion(current_rust_version, "1.101.0") >= 0) {
  driver <- system2(file.path(R.home("bin"), "Rcmd.exe"),
                    c("config", "SHLIB_LD"), stdout = TRUE)
  linker <- system(paste(driver, "-Wl,--version"), intern = TRUE, ignore.stderr = TRUE)[[1]]
  if (startsWith(linker, "GNU ld ") && utils::compareVersion(extract_semver(linker), "2.44") < 0) {
    libdir <- system2("rustc", c("--print", "target-libdir"), stdout = TRUE)
    lld <- file.path(dirname(libdir), "bin", "gcc-ld")
    if (!file.exists(file.path(lld, "ld.lld.exe"))) {
      stop("Rust 1.101 or later needs GNU ld 2.44 or later, or the LLD bundled with Rust.")
    }
    message("Using Rust's LLD instead of ", linker, ".")
    .win_link_flags <- sprintf('-fuse-ld=lld "-B%s"', lld)
  }
}

# if windows we replace in the Makevars.win.in
mv_fp <- ifelse(
  is_windows,
  "src/Makevars.win.in",
  "src/Makevars.in"
)

# set the output file
mv_ofp <- ifelse(
  is_windows,
  "src/Makevars.win",
  "src/Makevars"
)

# delete the existing Makevars{.win/.wasm}
if (file.exists(mv_ofp)) {
  message("Cleaning previous `", mv_ofp, "`.")
  invisible(file.remove(mv_ofp))
}

# read as a single string
mv_txt <- readLines(mv_fp)

# replace placeholder values
new_txt <- gsub("@CRAN_FLAGS@", .cran_flags, mv_txt) |>
  gsub("@PROFILE@", .profile, x = _) |>
  gsub("@CLEAN_TARGET@", .clean_targets, x = _) |>
  gsub("@LIBDIR@", .libdir, x = _) |>
  gsub("@TARGET@", .target, x = _) |>
  gsub("@WIN_LINK_FLAGS@", .win_link_flags, x = _, fixed = TRUE) |>
  gsub("@PANIC_EXPORTS@", .panic_exports, x = _) |>
  gsub("@MACOSX_DEPLOYMENT_TARGET_EXPORT@", .macosx_deployment_target_export, x = _)

message("Writing `", mv_ofp, "`.")
con <- file(mv_ofp, open = "wb")
writeLines(new_txt, con, sep = "\n")
close(con)

message("`tools/config.R` has finished.")
