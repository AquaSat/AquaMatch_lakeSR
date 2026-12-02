#' @title Find the most recent siteSR Drive id file
#'
#' @description
#' The siteSR Drive id files are labeled with the version of the siteSR group
#' that made them (e.g. `b_determine_RS_visibility/out/visible_site_id_v2026-10-29.csv`).
#' This function returns the path of the most recent version of an id file.
#'
#' @param siteSR_directory file path of the local siteSR pipeline
#' @param id_file_stem path of the id file relative to `siteSR_directory`,
#' without the version suffix or extension (e.g.
#' "b_determine_RS_visibility/out/visible_site_id")
#'
#' @returns file path of the most recent version of the id file. Errors if no
#' matching file exists.
#'
#'
latest_siteSR_id_file <- function(siteSR_directory, id_file_stem) {
  folder <- file.path(siteSR_directory, dirname(id_file_stem))
  pattern <- paste0("^", basename(id_file_stem), "_v\\d{4}-\\d{2}-\\d{2}\\.csv$")
  files <- sort(list.files(folder, pattern = pattern))
  if (length(files) == 0) {
    stop("There is no siteSR Drive id file matching ", id_file_stem,
         "_v[date].csv in ", siteSR_directory, ".")
  }
  file.path(folder, files[length(files)])
}
