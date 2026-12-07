#' Import officially downloaded MoSPI files for one survey year
#'
#' Reads the unit-level files you downloaded yourself from the MoSPI microdata portal
#' (<https://microdata.gov.in>) for one survey year and writes them to the local DuckDB
#' database. Nothing is downloaded and nothing leaves your computer.
#'
#' Supported formats are SPSS (`.sav`, as exported from Nesstar Explorer), Stata (`.dta`) and
#' CSV (`.csv`). Fixed-width text files must first be converted with the layout file MoSPI
#' supplies, and `.Nesstar` files must first be exported with Nesstar Explorer.
#'
#' Each data file becomes one table named `"<year>-<file name>"`, with column names cleaned by
#' [janitor::make_clean_names()]. CSV columns are stored as text so that codes keep their
#' leading zeros. Variable and value labels from `.sav` and `.dta` files, and variable labels
#' and record counts from any DDI (`.xml`) metadata file in `path`, are stored in the tables
#' `_variables`, `_value_labels` and `_files`.
#'
#' @param path A folder, or a `.zip` file, holding the official files for one survey year.
#' @param year Survey year, one of [available_datasets].
#' @param dir Database directory. Defaults to `plfs_path()` (see [plfs_file_path()]).
#' @param overwrite Replace tables already imported for this year. Defaults to `FALSE`.
#'
#' @return Invisibly, a data frame with one row per table written.
#' @seealso [plfs_sources()] for the official download links, [plfs_build()] to import several
#'   years at once, [plfs_validate()] to check the result.
#' @export
#'
#' @examples
#' files <- plfs_example_files(tempfile("plfs-raw-"))
#' db <- tempfile("plfs-db-")
#' plfs_import(files, year = available_datasets[1], dir = db)
#' plfs_delete_dir(db)
plfs_import <- function(path, year, dir = plfs_path(), overwrite = FALSE) {
  year <- match.arg(year, plfs::available_datasets)
  if (!file.exists(path)) stop("`path` does not exist: ", path)
  if (grepl("\\.zip$", path, ignore.case = TRUE)) {
    ex <- tempfile("plfs-unzip-")
    utils::unzip(path, exdir = ex)
    on.exit(unlink(ex, recursive = TRUE), add = TRUE)
    path <- ex
  }
  files <- list.files(path, "\\.(sav|dta|csv)$", full.names = TRUE, recursive = TRUE, ignore.case = TRUE)
  if (!length(files)) {
    nest <- list.files(path, "\\.nesstar$", recursive = TRUE, ignore.case = TRUE)
    stop("No .sav, .dta or .csv files found in ", path,
         if (length(nest)) ". Export the .Nesstar file to SPSS (.sav) with Nesstar Explorer first." else ".")
  }
  # files with "rectified" in the name come last, as in the original tidying script
  files <- sort(files)
  files <- c(files[!grepl("rectified", files)], files[grepl("rectified", files)])
  ddi <- read_ddi_summary(list.files(path, "\\.xml$", full.names = TRUE, recursive = TRUE))

  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  con <- DBI::dbConnect(duckdb::duckdb(), plfs_file_path(dir))
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  init_meta(con)
  old <- DBI::dbGetQuery(con, "SELECT \"table\" FROM \"_files\" WHERE year = ?", params = list(year))$table
  if (length(old)) {
    if (!overwrite) stop("Year ", year, " is already in the database. Use overwrite = TRUE to replace it.")
    for (t in old) DBI::dbRemoveTable(con, t)
    for (m in c("_files", "_variables", "_value_labels"))
      DBI::dbExecute(con, sprintf("DELETE FROM \"%s\" WHERE year = ?", m), params = list(year))
  }

  out <- lapply(files, function(f) {
    stem <- sub("\\.[^.]+$", "", basename(f))
    tab <- paste0(year, "-", stem)
    msg(sprintf("Importing %s ...", tab))
    ext <- tolower(tools::file_ext(f))
    if (ext == "csv") {
      orig <- names(utils::read.csv(f, nrows = 1, check.names = FALSE))
      clean <- janitor::make_clean_names(orig)
      sel <- paste(sprintf("\"%s\" AS \"%s\"", gsub("\"", "\"\"", orig), clean), collapse = ", ")
      DBI::dbExecute(con, sprintf(
        "CREATE TABLE \"%s\" AS SELECT %s FROM read_csv('%s', header = true, all_varchar = true)",
        tab, sel, gsub("'", "''", normalizePath(f, winslash = "/"))))
      labs <- data.frame(variable = clean, original_name = orig, label = NA_character_)
      vlabs <- NULL
    } else {
      d <- if (ext == "sav") haven::read_sav(f) else haven::read_dta(f)
      orig <- names(d)
      clean <- janitor::make_clean_names(orig)
      lab <- vapply(d, function(x) { l <- attr(x, "label", exact = TRUE); if (is.null(l)) NA_character_ else as.character(l)[1] }, "")
      labs <- data.frame(variable = clean, original_name = orig, label = unname(lab))
      vlabs <- do.call(rbind, lapply(seq_along(d), function(i) {
        v <- attr(d[[i]], "labels", exact = TRUE)
        if (is.null(v) || !length(v)) return(NULL)
        data.frame(variable = clean[i], value = as.character(unname(v)), label = names(v))
      }))
      d <- haven::zap_formats(haven::zap_labels(d))
      names(d) <- clean
      DBI::dbWriteTable(con, tab, as.data.frame(d))
      rm(d); invisible(gc())
    }
    n <- DBI::dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM \"%s\"", tab))$n
    exp_n <- ddi$cases[match(tolower(stem), tolower(ddi$file))]
    if (!is.null(ddi$vars) && nrow(ddi$vars)) {
      dv <- ddi$vars[tolower(ddi$vars$file) == tolower(stem), ]
      fill <- is.na(labs$label)
      labs$label[fill] <- dv$label[match(tolower(labs$original_name[fill]), tolower(dv$name))]
    }
    DBI::dbAppendTable(con, "_variables", data.frame(year = year, table = tab, labs))
    if (!is.null(vlabs)) DBI::dbAppendTable(con, "_value_labels", data.frame(year = year, table = tab, vlabs))
    row <- data.frame(year = year, table = tab, source_file = basename(f), rows = as.numeric(n),
                      columns = length(clean), expected_rows = as.numeric(exp_n),
                      imported_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
                      package_version = as.character(utils::packageVersion("plfs")))
    DBI::dbAppendTable(con, "_files", row)
    row
  })
  invisible(do.call(rbind, out))
}

#' Build the local database from a folder of official downloads
#'
#' Imports every supported survey year found in `raw_dir`. Each year must sit in its own
#' sub-folder or `.zip` file whose name contains the year, written either as `"2023-24"` or
#' `"202324"`. Years that are missing are listed with their official download link.
#'
#' @param raw_dir Folder holding one sub-folder or `.zip` file per survey year.
#' @param years Survey years to import. Defaults to all of [available_datasets].
#' @param dir Database directory. Defaults to `plfs_path()`.
#' @param overwrite Replace years already in the database. Defaults to `FALSE`, which skips them.
#' @param validate Run [plfs_validate()] afterwards. Defaults to `TRUE`.
#'
#' @return Invisibly, the validation results (or the import summary if `validate = FALSE`).
#' @export
#'
#' @examples
#' raw <- tempfile("plfs-raw-")
#' y <- available_datasets[1]
#' plfs_example_files(file.path(raw, gsub("-", "", y)), year = y)
#' db <- tempfile("plfs-db-")
#' res <- plfs_build(raw, years = available_datasets[1], dir = db)
#' res
#' plfs_delete_dir(db)
plfs_build <- function(raw_dir, years = plfs::available_datasets, dir = plfs_path(),
                      overwrite = FALSE, validate = TRUE) {
  years <- match.arg(years, plfs::available_datasets, several.ok = TRUE)
  cand <- list.files(raw_dir, full.names = TRUE)
  src <- plfs_sources()
  done <- if (file.exists(plfs_file_path(dir))) {
    con <- DBI::dbConnect(duckdb::duckdb(), plfs_file_path(dir), read_only = TRUE)
    y <- if (DBI::dbExistsTable(con, "_files")) unique(DBI::dbGetQuery(con, "SELECT year FROM \"_files\"")$year) else character()
    DBI::dbDisconnect(con, shutdown = TRUE)
    y
  } else character()
  res <- list()
  for (y in years) {
    pat <- paste0("(", y, "|", gsub("-", "", y), ")")
    hit <- cand[grepl(pat, basename(cand))]
    if (!length(hit)) {
      msg(sprintf("%s: no files found. Download them from %s", y, src$download_url[src$year == y]))
      next
    }
    if (y %in% done && !overwrite) { msg(sprintf("%s: already imported, skipped.", y)); next }
    res[[y]] <- plfs_import(hit[1], y, dir = dir, overwrite = overwrite)
  }
  if (validate && file.exists(plfs_file_path(dir))) return(invisible(plfs_validate(dir)))
  invisible(do.call(rbind, res))
}

#' Connect to the local database
#'
#' @param dir Database directory. Defaults to `plfs_path()`.
#' @param read_only Open the database read-only. Defaults to `TRUE`.
#' @return A DBI connection. Close it with `DBI::dbDisconnect(con, shutdown = TRUE)`.
#' @export
#' @examples
#' db <- plfs_example_db()
#' con <- plfs_connect(db)
#' DBI::dbListTables(con)
#' DBI::dbDisconnect(con, shutdown = TRUE)
#' plfs_delete_dir(db)
plfs_connect <- function(dir = plfs_path(), read_only = TRUE) {
  f <- plfs_file_path(dir)
  if (!file.exists(f)) stop("No database found at ", f, ". Build one with plfs_build() or plfs_import().")
  DBI::dbConnect(duckdb::duckdb(), f, read_only = read_only)
}

#' @keywords internal
init_meta <- function(con) {
  if (!DBI::dbExistsTable(con, "_files"))
    DBI::dbExecute(con, "CREATE TABLE \"_files\" (year VARCHAR, \"table\" VARCHAR, source_file VARCHAR, rows DOUBLE,
      columns INTEGER, expected_rows DOUBLE, imported_at VARCHAR, package_version VARCHAR)")
  if (!DBI::dbExistsTable(con, "_variables"))
    DBI::dbExecute(con, "CREATE TABLE \"_variables\" (year VARCHAR, \"table\" VARCHAR, variable VARCHAR,
      original_name VARCHAR, label VARCHAR)")
  if (!DBI::dbExistsTable(con, "_value_labels"))
    DBI::dbExecute(con, "CREATE TABLE \"_value_labels\" (year VARCHAR, \"table\" VARCHAR, variable VARCHAR,
      value VARCHAR, label VARCHAR)")
}

#' Delete a database directory created in examples or tests
#'
#' A thin wrapper around [unlink()] for directories made with [tempfile()]. To remove the
#' default database use [plfs_delete()].
#'
#' @param dir Directory to delete.
#' @return `NULL`, invisibly.
#' @export
#' @examples
#' d <- tempfile(); dir.create(d); plfs_delete_dir(d)
plfs_delete_dir <- function(dir) {
  unlink(dir, recursive = TRUE)
  invisible(NULL)
}
