#' Validate the local database
#'
#' Runs checks on every imported table and returns one row per check. Nothing is changed.
#'
#' * **observations**: the table has rows, and the row count equals the record count in the
#'   official DDI metadata when that was supplied.
#' * **identifiers**: no fully duplicated records, and, for tables matched by `ids`, no
#'   duplicated identifier combinations.
#' * **weights**: columns whose names match `weight_pattern` are numeric, never missing and
#'   positive.
#' * **missing**: columns that are entirely empty are reported.
#' * **consistency**: tables with the same file name in different years have the same columns.
#'   Added or dropped columns are reported as warnings, because questionnaires change.
#'
#' @param dir Database directory. Defaults to `plfs_path()`.
#' @param ids Optional named list. Each name is a regular expression matched against table
#'   names, and each element is a character vector of identifier columns, for example
#'   `list("hh" = c("fsu", "hh_no"))`. Identifier names differ between survey rounds, so none are
#'   assumed by default: take them from the round's DDI metadata or data layout file.
#' @param weight_pattern Regular expression for survey-weight columns.
#'
#' @return A data frame with columns `check`, `table`, `status` (`"pass"`, `"warn"` or
#'   `"fail"`) and `detail`.
#' @export
#'
#' @examples
#' db <- plfs_example_db()
#' plfs_validate(db, ids = plfs_example_ids())
#' plfs_delete_dir(db)
plfs_validate <- function(dir = plfs_path(), ids = NULL,
                         weight_pattern = "(^|_)(mult|mlt|wgt|weight|multiplier)(_|$)") {
  con <- plfs_connect(dir)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
  files <- DBI::dbGetQuery(con, "SELECT * FROM \"_files\" ORDER BY year, \"table\"")
  q <- function(sql) DBI::dbGetQuery(con, sql)
  qi <- function(x) paste0("\"", gsub("\"", "\"\"", x), "\"")
  out <- list()
  add <- function(check, table, status, detail) out[[length(out) + 1]] <<-
    data.frame(check = check, table = table, status = status, detail = detail)

  for (i in seq_len(nrow(files))) {
    t <- files$table[i]
    cols <- DBI::dbListFields(con, t)
    n <- q(sprintf("SELECT COUNT(*) AS n FROM %s", qi(t)))$n    # current count, not the count at import
    # observations
    if (n == 0) add("observations", t, "fail", "table is empty")
    else if (is.na(files$expected_rows[i])) add("observations", t, "pass", sprintf("%s rows (no DDI count to compare)", format(n, big.mark = ",")))
    else if (n == files$expected_rows[i]) add("observations", t, "pass", sprintf("%s rows, as in the DDI metadata", format(n, big.mark = ",")))
    else add("observations", t, "fail", sprintf("%s rows, DDI metadata says %s", format(n, big.mark = ","), format(files$expected_rows[i], big.mark = ",")))
    # identifiers
    distinct <- q(sprintf("SELECT COUNT(*) AS n FROM (SELECT DISTINCT * FROM %s)", qi(t)))$n
    add("identifiers", t, if (distinct == n) "pass" else "warn",
        if (distinct == n) "no fully duplicated records" else sprintf("%s fully duplicated records", n - distinct))
    for (p in names(ids)) {
      if (!grepl(p, sub("^[0-9-]+-", "", t), ignore.case = TRUE)) next
      k <- intersect(ids[[p]], cols)
      if (length(k) < length(ids[[p]])) {
        add("identifiers", t, "warn", paste("identifier columns not found:", paste(setdiff(ids[[p]], cols), collapse = ", ")))
        next
      }
      dup <- q(sprintf("SELECT COUNT(*) AS n FROM (SELECT %s FROM %s GROUP BY ALL HAVING COUNT(*) > 1)",
                       paste(qi(k), collapse = ", "), qi(t)))$n
      add("identifiers", t, if (dup == 0) "pass" else "fail",
          sprintf("%s unique on (%s)%s", if (dup == 0) "records" else "records not", paste(k, collapse = ", "),
                  if (dup == 0) "" else sprintf(": %s duplicated keys", dup)))
    }
    # missing values, in one pass
    nn <- q(sprintf("SELECT %s FROM %s", paste(sprintf("COUNT(%s) AS %s", qi(cols), qi(cols)), collapse = ", "), qi(t)))
    empty <- cols[unlist(nn) == 0]
    if (n > 0) add("missing", t, if (length(empty)) "warn" else "pass",
                   if (length(empty)) paste("entirely empty:", paste(empty, collapse = ", "))
                   else sprintf("%.1f%% of cells missing", 100 * (1 - sum(unlist(nn)) / (n * length(cols)))))
    # weights
    w <- cols[grepl(weight_pattern, cols, ignore.case = TRUE)]
    for (v in w) {
      r <- q(sprintf("SELECT COUNT(*) - COUNT(TRY_CAST(%s AS DOUBLE)) AS miss,
                       SUM(CASE WHEN TRY_CAST(%s AS DOUBLE) <= 0 THEN 1 ELSE 0 END) AS nonpos FROM %s", qi(v), qi(v), qi(t)))
      bad <- r$miss + ifelse(is.na(r$nonpos), 0, r$nonpos)
      add("weights", t, if (bad == 0) "pass" else "fail",
          if (bad == 0) sprintf("%s numeric and positive", v)
          else sprintf("%s: %s missing or non-numeric, %s zero or negative", v, r$miss, r$nonpos))
    }
  }
  # consistency across years: same file name, same columns
  if (nrow(files)) {
    files$stem <- tolower(sub("^[0-9]{4}-[0-9]{2}-", "", files$table))
    for (s in unique(files$stem)) {
      tt <- files$table[files$stem == s]
      if (length(tt) < 2) next
      cl <- lapply(tt, function(t) DBI::dbListFields(con, t))
      for (j in seq_along(tt)[-1]) {
        added <- setdiff(cl[[j]], cl[[j - 1]]); dropped <- setdiff(cl[[j - 1]], cl[[j]])
        ok <- !length(added) && !length(dropped)
        add("consistency", tt[j], if (ok) "pass" else "warn",
            if (ok) sprintf("same columns as %s", tt[j - 1])
            else sprintf("vs %s: %d added (%s), %d dropped (%s)", tt[j - 1], length(added),
                         paste(utils::head(added, 5), collapse = ", "), length(dropped),
                         paste(utils::head(dropped, 5), collapse = ", ")))
      }
    }
  }
  res <- do.call(rbind, out)
  if (is.null(res)) res <- data.frame(check = character(), table = character(), status = character(), detail = character())
  if (any(res$status == "fail")) msg(sprintf("%d check(s) failed. See the `detail` column.", sum(res$status == "fail")))
  res
}
