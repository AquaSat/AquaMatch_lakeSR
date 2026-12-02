#' @title Check for a download-only configuration
#'
#' @description
#' Run before `tar_make()` (see `run_targets.Rmd`). If every on/off setting in
#' the general configuration is FALSE, the pipeline only downloads the
#' published lakeSR files for `qa_version` and recalculates the handoff
#' coefficients (-e- group). The AquaMatchr package provides both, so in that
#' case this explains the alternative and, in an interactive session, asks
#' whether to continue.
#'
#' @param targets_script file path of the {targets} script, from which the
#' general configuration name (`general_config`) is read. Defaults to
#' "_targets.R".
#'
#' @returns TRUE (invisibly) if any on/off setting is TRUE or you choose to
#' continue, otherwise FALSE (invisibly).
#'
#'
check_download_only <- function(targets_script = "_targets.R") {

  # get the general configuration name set in the targets script
  line <- grep("^\\s*general_config\\s*<-", readLines(targets_script),
               value = TRUE)
  if (length(line) != 1) {
    stop("Could not find `general_config` in ", targets_script, call. = FALSE)
  }
  general_config <- sub("^\\s*general_config\\s*<-\\s*[\"']([^\"']+)[\"'].*$",
                        "\\1", line)
  cfg <- config::get(config = general_config)

  switches <- c("calculate_centers", "run_GEE", "run_QA", "share_to_Drive",
                "update_bookdown")
  if (any(vapply(switches, function(s) isTRUE(cfg[[s]]), logical(1)))) {
    return(invisible(TRUE))
  }

  message("All on/off settings in the '", general_config, "' configuration ",
          "are FALSE, so this pipeline would only download the published ",
          "lakeSR files (qa_version ", cfg$qa_version, ") and recalculate the ",
          "handoff coefficients. The AquaMatchr package ",
          "(https://github.com/AquaSat/AquaMatchr) provides both the lakeSR ",
          "files and the handoff coefficients, and is the easier route if you ",
          "do not need to re-run any part of this workflow.")

  if (!interactive()) {
    message("Not continuing: this check needs an interactive R session to ",
            "confirm.")
    return(invisible(FALSE))
  }

  answer <- isTRUE(utils::askYesNo("Continue with this pipeline anyway?",
                                   default = FALSE))
  invisible(answer)

}
