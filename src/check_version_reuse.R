#' @title Check for reuse of published version labels
#'
#' @description
#' Run before `tar_make()` (see `run_targets.Rmd`). For each {targets} group
#' that the general configuration will run, checks whether the version label
#' it writes files under is already published, i.e. listed in the Drive id
#' files saved in this repository:
#'
#' - `calculate_centers`: `centers_version`, in the id files in
#'   `a_Calculate_Centers/out/`
#' - `run_GEE`: `run_date` in the GEE configuration file, in the id files in
#'   `b_pull_Landsat_SRST_poi/out/` and `c_collate_Landsat_data/out/`
#' - `run_QA`: `qa_version`, in the id files in `d_qa_filter_sort/out/`
#'
#' If any label is reused, the labels are listed and, in an interactive
#' session, you are asked whether to continue. The check uses the
#' configuration settings, not which targets are out of date, so it asks even
#' if the targets that would write the files are up to date.
#'
#' @param targets_script file path of the {targets} script, from which the
#' general configuration name (`general_config`) and the GEE configuration file
#' path (`poi_config`) are read. Defaults to "_targets.R".
#'
#' @returns TRUE (invisibly) if no published version label is reused or you
#' choose to continue, otherwise FALSE (invisibly).
#'
#'
check_version_reuse <- function(targets_script = "_targets.R") {

  # get the general configuration name and GEE configuration path set in the
  # targets script
  script <- readLines(targets_script)
  get_setting <- function(name) {
    line <- grep(paste0("^\\s*", name, "\\s*<-"), script, value = TRUE)
    if (length(line) != 1) {
      stop("Could not find `", name, "` in ", targets_script, call. = FALSE)
    }
    sub(paste0("^\\s*", name, "\\s*<-\\s*[\"']([^\"']+)[\"'].*$"), "\\1", line)
  }
  general_config <- get_setting("general_config")
  poi_config <- get_setting("poi_config")
  cfg <- config::get(config = general_config)

  # helper: paths of id files in folders whose names include a version label
  id_files_with <- function(folders, label) {
    unlist(lapply(folders, function(folder) {
      list.files(folder, pattern = paste0("drive_ids_v", label, "\\.csv$"),
                 full.names = TRUE)
    }))
  }

  reused <- character(0)

  if (isTRUE(cfg$calculate_centers)) {
    files <- id_files_with("a_Calculate_Centers/out", cfg$centers_version)
    if (length(files) > 0) {
      reused <- c(reused, paste0("centers_version ", cfg$centers_version, " (",
                                 paste(files, collapse = ", "), ")"))
    }
  }

  if (isTRUE(cfg$run_GEE)) {
    poi_yml <- unlist(yaml::read_yaml(poi_config))
    run_date <- poi_yml[grepl("run_date$", names(poi_yml))][[1]]
    files <- id_files_with(c("b_pull_Landsat_SRST_poi/out",
                             "c_collate_Landsat_data/out"), run_date)
    if (length(files) > 0) {
      reused <- c(reused, paste0("GEE run_date ", run_date, " (",
                                 paste(files, collapse = ", "), ")"))
    }
  }

  if (isTRUE(cfg$run_QA)) {
    files <- id_files_with("d_qa_filter_sort/out", cfg$qa_version)
    if (length(files) > 0) {
      reused <- c(reused, paste0("qa_version ", cfg$qa_version, " (",
                                 paste(files, collapse = ", "), ")"))
    }
  }

  if (length(reused) == 0) {
    message("No published version labels are reused in the '", general_config,
            "' configuration.")
    return(invisible(TRUE))
  }

  consequence <- if (isTRUE(cfg$share_to_Drive)) {
    paste("share_to_Drive is TRUE, so the published files on Google Drive",
          "with these labels would be overwritten.")
  } else {
    paste("Your local files would have these published labels but contain",
          "different data (and would replace any copies you downloaded).")
  }
  message("The '", general_config, "' configuration would write files under ",
          "version labels that are already published:\n",
          paste0("  - ", reused, collapse = "\n"), "\n", consequence, "\n",
          "If this is not intentional, change the version(s) in `config.yml` ",
          "or the GEE configuration file.")

  if (!interactive()) {
    message("Not continuing: this check needs an interactive R session to ",
            "confirm.")
    return(invisible(FALSE))
  }

  answer <- isTRUE(utils::askYesNo("Continue anyway?", default = FALSE))
  invisible(answer)

}
