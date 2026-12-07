#' Read a DDI metadata file from the MoSPI microdata portal
#'
#' MoSPI publishes DDI (Data Documentation Initiative) XML metadata for each survey. This
#' function reads one file into a nested list, trims stray whitespace and flattens unnamed
#' list levels, as the original tidying script did.
#'
#' @param file Path to a DDI `.xml` file.
#' @return A list with one element, `codeBook`.
#' @export
#' @examples
#' f <- file.path(plfs_example_files(tempfile("plfs-raw-")), "ddi.xml")
#' str(plfs_read_ddi(f)$codeBook$fileDscr, max.level = 2)
plfs_read_ddi <- function(file) {
  d2 <- xml2::as_list(xml2::read_xml(file))
  d2 <- d2$codeBook
  d2 <- list(codeBook = d2)
  d2 <- trim_recursive(d2)
  normalize_lists(d2)
}

#' Record counts and variable labels from DDI files
#' @keywords internal
read_ddi_summary <- function(files) {
  cases <- data.frame(file = character(), cases = numeric())
  vars <- data.frame(file = character(), name = character(), label = character())
  for (f in files) {
    x <- try(xml2::xml_ns_strip(xml2::read_xml(f)), silent = TRUE)
    if (inherits(x, "try-error")) next
    fd <- xml2::xml_find_all(x, ".//fileDscr")
    ids <- xml2::xml_attr(fd, "ID")
    nm <- xml2::xml_text(xml2::xml_find_first(fd, ".//fileName"))
    nm <- sub("[.][A-Za-z]+$", "", trimws(nm))
    n <- suppressWarnings(as.numeric(xml2::xml_text(xml2::xml_find_first(fd, ".//caseQnty"))))
    cases <- rbind(cases, data.frame(file = nm, cases = n))
    v <- xml2::xml_find_all(x, ".//dataDscr/var")
    if (length(v)) {
      vf <- xml2::xml_attr(v, "files")
      vars <- rbind(vars, data.frame(file = nm[match(vf, ids)], name = xml2::xml_attr(v, "name"),
                                     label = trimws(xml2::xml_text(xml2::xml_find_first(v, "labl")))))
    }
  }
  list(cases = cases$cases, file = cases$file, vars = vars)
}

# remove extra whitespace from list elements and from character attributes
# e.g. $citation$prodStmt$producer[[1]] == "\n  Industrial Statistics Wing\n"
# should become "Industrial Statistics Wing"

#' @keywords internal
trim_recursive <- function(x) {
  # trim character vectors
  if (is.character(x)) {
    return(trimws(x))
  }

  # if atomic but not character, leave as is
  if (!is.list(x)) {
    return(x)
  }

  # if list, recurse into elements and also trim any character attributes
  x <- lapply(x, trim_recursive)

  # trim character attributes
  attrs <- attributes(x)
  if (!is.null(attrs)) {
    for (an in names(attrs)) {
      if (is.character(attrs[[an]])) {
        attrs[[an]] <- trimws(attrs[[an]])
      }
    }
    attributes(x) <- attrs
  }

  # Additionally, some lists carry attributes on their elements; normalize those
  x <- lapply(x, function(el) {
    if (!is.null(attributes(el))) {
      at <- attributes(el)
      for (an in names(at)) {
        if (is.character(at[[an]])) {
          at[[an]] <- trimws(at[[an]])
        }
      }
      attributes(el) <- at
    }
    el
  })

  x
}

# unwrap/splice list elements whose names are NA or empty so their children move up
# e.g. $<NA>$var$sumStat -> $var$sumStat
#' @keywords internal
normalize_lists <- function(x) {
  if (!is.list(x)) {
    return(x)
  }

  # recurse first
  x <- lapply(x, normalize_lists)

  nms <- names(x)
  if (is.null(nms)) {
    return(x)
  }

  new <- list()
  new_nms <- character()

  for (i in seq_along(x)) {
    nm <- nms[i]
    el <- x[[i]]

    # skip empty list elements
    if (is.list(el) && length(el) == 0) next

    if (is.na(nm) || nm == "") {
      if (is.list(el) && length(el) > 0) {
        inner_nms <- names(el)
        if (is.null(inner_nms)) {
          for (j in seq_along(el)) {
            # skip empty inner elements
            if (is.list(el[[j]]) && length(el[[j]]) == 0) next
            new <- c(new, list(el[[j]]))
            new_nms <- c(new_nms, ifelse(is.null(names(el)[j]), "", names(el)[j]))
          }
        } else {
          for (j in seq_along(el)) {
            if (is.list(el[[j]]) && length(el[[j]]) == 0) next
            new <- c(new, list(el[[j]]))
            new_nms <- c(new_nms, inner_nms[j])
          }
        }
      } else {
        new <- c(new, list(el))
        new_nms <- c(new_nms, "")
      }
    } else {
      new <- c(new, list(el))
      new_nms <- c(new_nms, nm)
    }
  }

  # remove any elements that are NULL
  keep <- vapply(new, function(e) !is.null(e), logical(1))
  if (length(keep) > 0) {
    new <- new[keep]
    new_nms <- new_nms[keep]
  }

  if (length(new) == 0) {
    return(list())
  }
  # assign names, but treat empty strings as unnamed
  if (all(new_nms == "")) {
    names(new) <- NULL
  } else {
    # replace empty name entries with NA so they become unnamed
    new_nms[new_nms == ""] <- NA_character_
    names(new) <- new_nms
  }

  new
}

