test_that("plfs_sources lists an official link for every supported year", {
  s <- plfs_sources()
  expect_identical(s$year, available_datasets)
  expect_true(all(grepl("^https://microdata\\.gov\\.in/NADA/index\\.php/catalog/[0-9]+/get-microdata$", s$download_url)))
  expect_false(anyDuplicated(s$catalog_id) > 0)
})

test_that("synthetic files import with labels, metadata and expected counts", {
  raw <- plfs_example_files(tempfile("plfs-raw-"))
  db <- tempfile("plfs-db-")
  on.exit(unlink(c(raw, db), recursive = TRUE), add = TRUE)
  res <- suppressMessages(plfs_import(raw, available_datasets[1], dir = db))
  expect_equal(nrow(res), 2)
  expect_equal(res$rows, res$expected_rows)
  con <- plfs_connect(db)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE, after = FALSE)
  expect_true(all(c(res$table, "_files", "_variables", "_value_labels") %in% DBI::dbListTables(con)))
  v <- DBI::dbGetQuery(con, "SELECT * FROM _variables")
  expect_false(anyNA(v$label))
  expect_gt(nrow(DBI::dbGetQuery(con, "SELECT * FROM _value_labels")), 0)
  # CSV codes keep their leading zeros
  csv_tab <- res$table[grepl("\\.csv$", res$source_file)]
  st <- DBI::dbGetQuery(con, sprintf("SELECT * FROM \"%s\" LIMIT 5", csv_tab))
  code <- grep("_code$|^state$", names(st), value = TRUE)[1]
  expect_true(all(nchar(st[[code]]) >= 2))
})

test_that("re-importing a year needs overwrite = TRUE, and a zip file is accepted", {
  raw <- plfs_example_files(tempfile("plfs-raw-"))
  db <- tempfile("plfs-db-")
  zipf <- tempfile(fileext = ".zip")
  on.exit(unlink(c(raw, db, zipf), recursive = TRUE), add = TRUE)
  suppressMessages(plfs_import(raw, available_datasets[1], dir = db))
  expect_error(suppressMessages(plfs_import(raw, available_datasets[1], dir = db)), "overwrite")
  utils::zip(zipf, list.files(raw, full.names = TRUE), flags = "-j -q")
  skip_if_not(file.exists(zipf), "no zip program available")
  res <- suppressMessages(plfs_import(zipf, available_datasets[1], dir = db, overwrite = TRUE))
  expect_equal(nrow(res), 2)
})

test_that("an empty folder and Nesstar-only folders give clear errors", {
  e <- tempfile("plfs-empty-"); dir.create(e)
  on.exit(unlink(e, recursive = TRUE), add = TRUE)
  expect_error(plfs_import(e, available_datasets[1], dir = tempfile()), "No .sav")
  file.create(file.path(e, "data.Nesstar"))
  expect_error(plfs_import(e, available_datasets[1], dir = tempfile()), "Nesstar Explorer")
})

test_that("the synthetic database passes validation", {
  db <- plfs_example_db()
  on.exit(unlink(db, recursive = TRUE), add = TRUE)
  v <- plfs_validate(db, ids = plfs_example_ids())
  expect_true(all(c("observations", "identifiers", "missing", "weights", "consistency") %in% v$check))
  expect_false(any(v$status == "fail"))
})

test_that("validation detects duplicates, bad weights, wrong counts and column changes", {
  db <- plfs_example_db()
  on.exit(unlink(db, recursive = TRUE), add = TRUE)
  con <- DBI::dbConnect(duckdb::duckdb(), plfs_file_path(db))
  f <- DBI::dbGetQuery(con, "SELECT \"table\" FROM _files ORDER BY year, \"table\"")$table
  t1 <- f[1]; t2 <- f[length(f)]
  w <- grep("(^|_)(mult|mlt)(_|$)", DBI::dbListFields(con, t1), value = TRUE)[1]
  DBI::dbExecute(con, sprintf("INSERT INTO \"%s\" SELECT * FROM \"%s\" LIMIT 1", t1, t1))
  DBI::dbExecute(con, sprintf("UPDATE \"%s\" SET \"%s\" = NULL WHERE rowid = 0", t1, w))
  DBI::dbExecute(con, sprintf("ALTER TABLE \"%s\" ADD COLUMN extra_col INTEGER", t2))
  DBI::dbDisconnect(con, shutdown = TRUE)
  v <- suppressMessages(plfs_validate(db, ids = plfs_example_ids()))
  expect_true(any(v$check == "observations" & v$table == t1 & v$status == "fail"))
  expect_true(any(v$check == "identifiers" & v$table == t1 & v$status != "pass"))
  expect_true(any(v$check == "weights" & v$table == t1 & v$status == "fail"))
  expect_true(any(v$check == "missing" & v$table == t2 & v$status == "warn"))
  expect_true(any(v$check == "consistency" & v$table == t2 & v$status == "warn"))
})

test_that("plfs_build lists years that are missing from the raw folder", {
  raw <- tempfile("plfs-raw-"); dir.create(raw)
  on.exit(unlink(raw, recursive = TRUE), add = TRUE)
  expect_message(plfs_build(raw, years = available_datasets[1], dir = tempfile(), validate = FALSE), "get-microdata")
})

test_that("DDI metadata are read and tidied", {
  raw <- plfs_example_files(tempfile("plfs-raw-"))
  on.exit(unlink(raw, recursive = TRUE), add = TRUE)
  d <- plfs_read_ddi(file.path(raw, "ddi.xml"))
  expect_named(d, "codeBook")
  expect_true("fileDscr" %in% names(d$codeBook))
})

test_that("the package ships no microdata or database files", {
  pkg <- system.file(package = "plfs")
  f <- list.files(pkg, recursive = TRUE, all.files = TRUE)
  expect_false(any(grepl("\\.(sav|dta|nesstar|zip|rar|duckdb)$|_duckdb_v.*\\.sql$", f, ignore.case = TRUE)))
})
