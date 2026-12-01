#' @title Check the general configuration settings
#'
#' @description
#' Stops with an informative message if the general configuration settings in
#' `config.yml` are missing, retired, or combined in a way that would produce
#' inconsistent data. This is run when the pipeline is defined (in
#' `_targets.R`), so problems are caught before any target runs.
#'
#' @param cfg list; the general configuration settings, from `config::get()`.
#'
#' @returns `cfg`, invisibly. Stops with an error if a check fails.
#'
#'
check_lakeSR_config <- function(cfg) {

  # all on/off settings must be TRUE or FALSE
  switches <- c("calculate_centers", "run_GEE", "run_QA", "share_to_Drive",
                "update_bookdown")
  is_set <- vapply(switches,
                   function(s) isTRUE(cfg[[s]]) || isFALSE(cfg[[s]]),
                   logical(1))
  if (any(!is_set)) {
    stop("These settings in `config.yml` must be TRUE or FALSE: ",
         paste0("`", switches[!is_set], "`", collapse = ", "),
         call. = FALSE)
  }

  # new centers change every `lakeSR_id`, so the Landsat data must be
  # re-acquired
  if (cfg$calculate_centers && !cfg$run_GEE) {
    stop("To re-calculate centers for lakeSR, `run_GEE` must be TRUE in ",
         "`config.yml` (new centers change every `lakeSR_id`, so the Landsat ",
         "data must be re-acquired).",
         call. = FALSE)
  }

  # new Landsat data must be QA'd locally, otherwise the published QA'd data
  # (which do not match the new Landsat data) would be downloaded
  if (cfg$run_GEE && !cfg$run_QA) {
    stop("To re-run GEE for lakeSR, `run_QA` must be TRUE in `config.yml`, so ",
         "the new Landsat data are QA'd (otherwise the published QA'd data, ",
         "which do not match the new Landsat data, would be downloaded).",
         call. = FALSE)
  }

  # the bookdown uses figures made in the QA steps
  if (cfg$update_bookdown && !cfg$run_QA) {
    stop("To render the bookdown, `run_QA` must be TRUE in `config.yml` to ",
         "make the QA figures used in the bookdown.",
         call. = FALSE)
  }

  # with every setting FALSE, the pipeline only downloads published files and
  # recalculates the handoffs, both of which AquaMatchr provides
  if (!any(vapply(switches, function(s) cfg[[s]], logical(1)))) {
    message("All on/off settings in `config.yml` are FALSE: this pipeline ",
            "will only download the published lakeSR files and recalculate ",
            "the handoff coefficients. The AquaMatchr package ",
            "(https://github.com/AquaSat/AquaMatchr) provides both.")
  }

  invisible(cfg)

}
