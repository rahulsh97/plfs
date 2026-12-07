#' Official MoSPI sources for each supported survey year
#'
#' The unit-level data are published by the Ministry of Statistics and Programme
#' Implementation (MoSPI) on its microdata portal. Downloading needs a free account on
#' <https://microdata.gov.in> and acceptance of MoSPI's terms of use. The package does not
#' download or redistribute the data.
#'
#' @return A data frame with the survey year, the portal catalogue number, the catalogue page
#'   and the page from which the data files are downloaded.
#' @export
#' @examples
#' plfs_sources()
plfs_sources <- function() {
  ids <- c("2018-19" = 216, "2019-20" = 217, "2020-21" = 206, "2021-22" = 214, "2022-23" = 210, "2023-24" = 213)
  data.frame(
    year = names(ids),
    catalog_id = unname(ids),
    title = paste("Periodic Labour Force Survey (PLFS)", names(ids)),
    catalog_url = paste0("https://microdata.gov.in/NADA/index.php/catalog/", unname(ids)),
    download_url = paste0("https://microdata.gov.in/NADA/index.php/catalog/", unname(ids), "/get-microdata"),
    stringsAsFactors = FALSE
  )
}

#' Write synthetic files that mimic an official download
#'
#' Creates a small folder that looks like one survey year downloaded from the MoSPI portal:
#' one SPSS (`.sav`) file, one CSV file and a DDI metadata file. All values are randomly
#' generated. They are not derived from, and do not resemble, any real respondent. Use them to
#' try [plfs_import()], [plfs_build()] and [plfs_validate()] without downloading microdata.
#'
#' @param path Folder to create.
#' @param year Survey year to label the files with.
#' @param n Number of synthetic households.
#' @param seed Random seed.
#' @return `path`, invisibly.
#' @export
#' @examples
#' p <- plfs_example_files(tempfile("plfs-raw-"))
#' list.files(p)
plfs_example_files <- function(path = tempfile("plfs-raw-"), year = plfs::available_datasets[1], n = 200, seed = 1) {
  year <- match.arg(year, plfs::available_datasets)
  dir.create(path, recursive = TRUE, showWarnings = FALSE)
  set.seed(seed)

  spec <- list(
    example_hh = list(fsu = "First-stage sampling unit", hh_no = "Household number in the FSU", state = "State or UT code",
      sector = "Sector", hh_size = "Household size", mult = "Sub-sample multiplier"),
    example_person = list(fsu = "First-stage sampling unit", hh_no = "Household number in the FSU",
      person_no = "Person serial number", sex = "Sex", age = "Age in completed years",
      status_code = "Usual principal activity status", nic_code = "Industry of work (NIC-2008, 5-digit)",
      nco_code = "Occupation (3-digit)", earnings = "Earnings in the reference period (Rs)", mult = "Sub-sample multiplier"))
  f1 <- data.frame(fsu = 10000 + seq_len(n) %/% 8, hh_no = seq_len(n) %% 8 + 1,
    state = sprintf("%02d", sample(1:36, n, TRUE)),
    sector = haven::labelled(sample(1:2, n, TRUE), c(rural = 1, urban = 2), label = "Sector"),
    hh_size = sample(1:9, n, TRUE), mult = round(stats::runif(n, 50, 5000), 2))
  np <- sample(1:5, n, TRUE)
  f2 <- data.frame(fsu = rep(f1$fsu, np), hh_no = rep(f1$hh_no, np), person_no = sequence(np))
  m <- nrow(f2)
  f2$sex <- sample(1:2, m, TRUE); f2$age <- sample(0:90, m, TRUE)
  f2$status_code <- sample(c(11, 12, 21, 31, 51, 81, 91, 92), m, TRUE)
  f2$nic_code <- sprintf("%05d", sample(c(1111, 10712, 47211, 96020, 85101), m, TRUE))
  f2$nco_code <- sprintf("%03d", sample(c(611, 514, 522, 931), m, TRUE))
  f2$earnings <- ifelse(f2$status_code %in% c(11, 12, 21, 31, 51), round(stats::runif(m, 2000, 40000)), NA)
  f2$mult <- rep(f1$mult, np)
  haven::write_sav(f1, file.path(path, paste0(names(spec)[1], ".sav")))
  utils::write.csv(f2, file.path(path, paste0(names(spec)[2], ".csv")), row.names = FALSE)
  var_xml <- function(d, fid) paste0(vapply(names(d), function(v) sprintf(
    "<var ID=\"%s_%s\" name=\"%s\" files=\"%s\"><labl>%s</labl></var>", fid, v, v, fid,
    if (is.null(spec[[fid]][[v]])) v else spec[[fid]][[v]]), ""), collapse = "\n")
  xml <- sprintf(paste0(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<codeBook xmlns=\"ddi:codebook:2_5\">\n",
    "<stdyDscr><citation><titlStmt><titl>Synthetic example, Periodic Labour Force Survey (PLFS) %s</titl></titlStmt></citation></stdyDscr>\n",
    "<fileDscr ID=\"%s\"><fileTxt><fileName>%s</fileName><dimensns><caseQnty>%d</caseQnty></dimensns></fileTxt></fileDscr>\n",
    "<fileDscr ID=\"%s\"><fileTxt><fileName>%s</fileName><dimensns><caseQnty>%d</caseQnty></dimensns></fileTxt></fileDscr>\n",
    "<dataDscr>\n%s\n%s\n</dataDscr>\n</codeBook>\n"),
    year, names(spec)[1], names(spec)[1], nrow(f1), names(spec)[2], names(spec)[2], nrow(f2),
    var_xml(f1, names(spec)[1]), var_xml(f2, names(spec)[2]))
  writeLines(xml, file.path(path, "ddi.xml"))
  invisible(path)
}

#' Identifier columns of the synthetic example files
#'
#' For use with [plfs_validate()] on a database built from [plfs_example_files()].
#' @return A named list of identifier columns.
#' @export
#' @examples
#' plfs_example_ids()
plfs_example_ids <- function() list("example_hh" = c("fsu", "hh_no"), "example_person" = c("fsu", "hh_no", "person_no"))

#' Build a small synthetic database for demonstrations and tests
#'
#' Writes synthetic files for the first two supported survey years with
#' [plfs_example_files()] and imports them into a new database in a temporary directory.
#'
#' @param dir Database directory. Defaults to a new temporary directory.
#' @return `dir`, invisibly.
#' @export
#' @examples
#' db <- plfs_example_db()
#' con <- plfs_connect(db)
#' DBI::dbGetQuery(con, "SELECT year, \"table\", rows FROM _files")
#' DBI::dbDisconnect(con, shutdown = TRUE)
#' plfs_delete_dir(db)
plfs_example_db <- function(dir = tempfile("plfs-db-")) {
  raw <- tempfile("plfs-raw-")
  on.exit(unlink(raw, recursive = TRUE), add = TRUE)
  yrs <- utils::head(plfs::available_datasets, 2)
  for (i in seq_along(yrs)) plfs_example_files(file.path(raw, gsub("-", "", yrs[i])), year = yrs[i], seed = i)
  suppressMessages(plfs_build(raw, years = yrs, dir = dir, validate = FALSE))
  invisible(dir)
}
