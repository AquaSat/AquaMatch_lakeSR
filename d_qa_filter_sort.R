# Source functions for this {targets} list
tar_source("d_qa_filter_sort/src/")

# High-level QA filter and handoff calculations -----------------------------
# This {targets} list applies some rudimentary QA to the Landsat stacks and saves
# them as one lakeSR feather file per mission and DSWE type, along with 
# scene-level metadata exports. This group runs completely or downloads 
# existing files based on two general configuration settings:
#
# - `run_QA`: if TRUE, the QA steps are run locally on the collated files from
#   the -c- group, streaming the QA'd data straight into the lakeSR files. If 
#   FALSE, the lakeSR files and metadata exports for `qa_version` are 
#   downloaded from Drive.
# - `share_to_Drive` (admin updates only): if TRUE (and `run_QA` is TRUE), the
#   sorted .csv files for the EDI data release are also made from the lakeSR
#   files (LS 4/9 are complete .csv files, LS 578 are broken up by HUC2 for 
#   memory and space considerations), and the lakeSR files and metadata 
#   exports are sent to Google Drive, with Drive file information saved in 
#   `d_qa_filter_sort/out/`. The sorted .csv files are not sent to Drive.

if (config::get(config = general_config)$run_QA) {
  
  d_qa_filter_sort <- list(
    
    # Check for folder architecture -------------------------------------------
    
    tar_target(
      name = d_check_dir_structure,
      command = {
        # make directories if needed
        directories <- c("d_qa_filter_sort/sort/",
                         "d_qa_filter_sort/out/")
        walk(directories, function(dir) {
          if(!dir.exists(dir)){
            dir.create(dir)
          }
        })
      },
      cue = tar_cue("always"),
      deployment = "main",
    ),
    
    # get the appropriate version date to filter files, just in case there is more
    # than one version
    tar_target(
      name = d_gee_version_identifier,
      command = {
        if (lakeSR_config$run_GEE) {
          b_yml_poi$run_date 
        } else { 
          lakeSR_config$collated_version 
        }
      }
    ),
    
    # get the appropriate date for the qa/filtered files
    tar_target(
      name = d_qa_version_identifier,
      command = lakeSR_config$qa_version
    ),
    
    
    # collate and qa each mission ---------------------------------------------------
    
    # Because the LS5 and 7 missions are absolutely huge data tables, and use 
    # nearly all of a 32GB memory limit within R, we continue to process the Landsat
    # data in chunks per mission. 
    
    tar_target(
      name = d_mission_identifiers,
      command = tibble(mission_id = c("LT04", "LT05", "LE07", "LC08", "LC09"),
                       mission_names = c("Landsat 4", "Landsat 5", "Landsat 7", "Landsat 8", "Landsat 9"))
    ),
    
    # track metadata files, we'll use those in the filtering process
    tar_files(
      name = d_metadata_files,
      command = c_collated_files %>% 
        .[grepl("metadata", .)]
    ),
    
    # metadata - these are used in the -e- group (get_matches()) and are sent to
    # Drive in admin updates (`share_to_Drive`)
    tar_target(
      name = d_Landsat_metadata_formatted,
      command = prep_LS_metadata_for_export(file = d_metadata_files, 
                                            file_type = "csv", 
                                            qa_identifier = d_qa_version_identifier,
                                            gee_identifier = d_gee_version_identifier,
                                            out_path = file.path("d_qa_filter_sort/sort",
                                                                 d_qa_version_identifier)),
      pattern = map(d_metadata_files), 
      packages = c("data.table", "tidyverse", "arrow", "stringi")
    ),

    # QA each mission and DSWE type, streaming the QA'd data straight into a 
    # single lakeSR feather file per mission and DSWE setting (same columns as
    # the sorted .csv files), saved in a folder for the QA version
    tar_target(
      name = d_lakeSR_files,
      command = {
        d_check_dir_structure
        qa_and_document_LS(mission_info = d_mission_identifiers,
                           dswe = c_dswe_types,
                           metadata_files = d_metadata_files,
                           collated_files = c_collated_files,
                           qa_identifier = d_qa_version_identifier,
                           out_dir = file.path("d_qa_filter_sort/out", 
                                               d_qa_version_identifier))
      },
      pattern = cross(c_dswe_types, d_mission_identifiers),
      packages = c("arrow", "data.table", "tidyverse", "ggrepel", "viridis", "stringi"),
      deployment = "main" # these are huge, so make sure this runs solo
    )

  )
  
  # Admin updates only: sorted .csv files and uploads to Drive ---------------
  
  if (config::get(config = general_config)$share_to_Drive) {
    
    d_qa_filter_sort <- c(d_qa_filter_sort, list(
      
      # collate qa'd data and sort as needed ------------------------------------
    
      # here, we collate small datasets (Landsat 4/9) into single .csv files, and 
      # collate larger datasets (Landsat 5-7-8) into multiple .csv's, sorted by HUC2.
      # these files are meant for users who have less memory available on their computer
      # or don't want to deal with the large feather files. In our EDI data release,
      # these files are compressed and provided as an additional obeject within the
      # data package. They are only made for admin updates and are not sent to
      # Drive (nothing downstream in this pipeline uses them).
    
      # create a list of HUC2's to map over
      tar_target(
        name = d_unique_huc2,
        command = unique(str_sub(a_poi_with_flags$lakeSR_id, 1, 2))
      ),
    
      # Landsat 4 is small enough for a single file
      tar_target(
        name = d_Landsat4_collated_data,
        command = sort_qa_Landsat_data(lakeSR_files = d_lakeSR_files, 
                                       qa_identifier = d_qa_version_identifier,
                                       mission_info = d_mission_identifiers %>% 
                                         filter(mission_names == "Landsat 4"),
                                       dswe = c_dswe_types,
                                       out_dir = file.path("d_qa_filter_sort/sort", 
                                                           d_qa_version_identifier)),
        pattern = map(c_dswe_types),
        packages = c("data.table", "tidyverse", "arrow", "stringi")
      ),
    
      # Landsat 5, 7, 8 need to be separated by HUC2
      tar_target(
        name = d_collated_Landsat5_by_huc2,
        command = sort_qa_Landsat_data(lakeSR_files = d_lakeSR_files,
                                       qa_identifier = d_qa_version_identifier,
                                       mission_info = d_mission_identifiers %>% 
                                         filter(mission_names == "Landsat 5"), 
                                       dswe = c_dswe_types, 
                                       HUC2 = d_unique_huc2,
                                       out_dir = file.path("d_qa_filter_sort/sort", 
                                                           d_qa_version_identifier)),
        pattern = cross(c_dswe_types, d_unique_huc2), 
        packages = c("data.table", "tidyverse", "arrow", "stringi")
      ),
    
      tar_target(
        name = d_collated_Landsat7_by_huc2,
        command = sort_qa_Landsat_data(lakeSR_files = d_lakeSR_files,
                                       qa_identifier = d_qa_version_identifier,
                                       mission_info = d_mission_identifiers %>% 
                                         filter(mission_names == "Landsat 7"), 
                                       dswe = c_dswe_types, 
                                       HUC2 = d_unique_huc2,
                                       out_dir = file.path("d_qa_filter_sort/sort", 
                                                           d_qa_version_identifier)),
        pattern = cross(c_dswe_types, d_unique_huc2), 
        packages = c("data.table", "tidyverse", "arrow", "stringi")
      ),
    
      tar_target(
        name = d_collated_Landsat8_by_huc2,
        command = sort_qa_Landsat_data(lakeSR_files = d_lakeSR_files,
                                       qa_identifier = d_qa_version_identifier,
                                       mission_info = d_mission_identifiers %>% 
                                         filter(mission_names == "Landsat 8"), 
                                       dswe = c_dswe_types, 
                                       HUC2 = d_unique_huc2,
                                       out_dir = file.path("d_qa_filter_sort/sort", 
                                                           d_qa_version_identifier)),
        pattern = cross(c_dswe_types, d_unique_huc2), 
        packages = c("data.table", "tidyverse", "arrow", "stringi")
      ),
    
      # Landsat 9 is small enough to be a single file.
      tar_target(
        name = d_Landsat9_collated_data,
        command = sort_qa_Landsat_data(lakeSR_files = d_lakeSR_files, 
                                       qa_identifier = d_qa_version_identifier,
                                       mission_info = d_mission_identifiers %>% 
                                         filter(mission_names == "Landsat 9"),
                                       dswe = c_dswe_types,
                                       out_dir = file.path("d_qa_filter_sort/sort", 
                                                           d_qa_version_identifier)),
        pattern = map(c_dswe_types),
        packages = c("data.table", "tidyverse", "arrow", "stringi")
      ),
      
      # make a list of the collated and sorted files created
      tar_target(
        name = d_all_sorted_Landsat_files,
        command = as.vector(c(d_Landsat4_collated_data, d_collated_Landsat5_by_huc2,
                              d_collated_Landsat7_by_huc2, d_collated_Landsat8_by_huc2,
                              d_Landsat9_collated_data, d_Landsat_metadata_formatted))
      ),
      
      # check for Drive folders and architecture per config setup
      tar_target(
        name = d_check_Drive_parent_folder,
        command = if (lakeSR_config$parent_Drive_folder != "") {
          tryCatch({
            drive_auth(lakeSR_config$google_email)
            drive_ls(lakeSR_config$parent_Drive_folder)
          }, error = function(e) {
            drive_mkdir(lakeSR_config$parent_Drive_folder)
          })
        },
        packages = "googledrive",
        cue = tar_cue("always")
      ),
    
      tar_target(
        name = d_check_Drive_metadata_folder,
        command =  {
          d_check_Drive_parent_folder
          tryCatch({
            drive_auth(lakeSR_config$google_email)
            if (lakeSR_config$parent_Drive_folder != "") {
              version_path <- paste0(lakeSR_config$parent_Drive_folder,
                                     paste0("QA_metadata_v", d_qa_version_identifier, "/"))
            } else {
              version_path <- paste0("QA_metadata_v", d_qa_version_identifier, "/")
            }
            drive_ls(version_path)
          }, error = function(e) {
            # if there is an error indicating the path does not exist, make directory path
            if (lakeSR_config$parent_Drive_folder != "") {
              drive_mkdir(path = lakeSR_config$parent_Drive_folder, name = paste0("QA_metadata_v", d_qa_version_identifier))
            } else {
              drive_mkdir(name = paste0("QA_metadata_v", d_qa_version_identifier))
            }
          })
          return(version_path)
        },
        packages = "googledrive",
        cue = tar_cue("always"),
        deployment = "main" # this ends up making a million folders if you use multicore
      ),

      tar_target(
        name = d_send_metadata_files_to_Drive,
        command = export_single_file(file_path = d_Landsat_metadata_formatted,
                                     drive_path = d_check_Drive_metadata_folder,
                                     google_email = lakeSR_config$google_email),
        packages = c("tidyverse", "googledrive"),
        pattern = map(d_Landsat_metadata_formatted)
      ),

      tar_target(
        name = d_save_metadata_drive_info,
        command = {
          d_check_dir_structure
          drive_ids <- d_send_metadata_files_to_Drive %>%
            select(name, id)
          write_csv(drive_ids,
                    paste0("d_qa_filter_sort/out/Landsat_metadata_export_drive_ids_v",
                           d_qa_version_identifier,
                           ".csv"))
          drive_ids
        },
        packages = c("tidyverse", "googledrive"),
        deployment = "main"
      ),
    
      tar_target(
        name = d_check_Drive_lakeSR_folder,
        command =  {
          d_check_Drive_parent_folder
          tryCatch({
            drive_auth(lakeSR_config$google_email)
            if (lakeSR_config$parent_Drive_folder != "") {
              version_path <- paste0(lakeSR_config$parent_Drive_folder,
                                     paste0("QA_feather_v", d_qa_version_identifier, "/"))
            } else {
              version_path <- paste0("QA_feather_v", d_qa_version_identifier, "/")
            }
            drive_ls(version_path)
          }, error = function(e) {
            # if there is an error indicating the path does not exist, make directory path
            if (lakeSR_config$parent_Drive_folder != "") {
              drive_mkdir(path = lakeSR_config$parent_Drive_folder, 
                          name = paste0("QA_feather_v", d_qa_version_identifier))
            } else {
              drive_mkdir(name = paste0("QA_feather_v", d_qa_version_identifier))
            }
          })
          return(version_path)
        },
        packages = "googledrive",
        cue = tar_cue("always"),
        deployment = "main" # this ends up making a million folders if you use multicore
      ),
    
      tar_target(
        name = d_send_lakeSR_files_to_Drive,
        command = export_single_file(file_path = d_lakeSR_files,
                                     drive_path = d_check_Drive_lakeSR_folder,
                                     google_email = lakeSR_config$google_email),
        packages = c("tidyverse", "googledrive"),
        pattern = map(d_lakeSR_files)
      ),
    
      tar_target(
        name = d_save_lakeSR_drive_info,
        command = {
          d_check_dir_structure
          drive_ids <- d_send_lakeSR_files_to_Drive %>% 
            select(name, id)
          write_csv(drive_ids,
                    paste0("d_qa_filter_sort/out/Landsat_QA_feather_files_drive_ids_v",
                           d_qa_version_identifier,
                           ".csv"))
          drive_ids
        },
        packages = c("tidyverse", "googledrive"),
        deployment = "main"
      )

    ))
    
  }
  
} else {
  
  d_qa_filter_sort <- list(
    
    # Check for folder architecture -------------------------------------------
    
    tar_target(
      name = d_check_dir_structure,
      command = {
        # make directories if needed
        directories <- c(file.path("d_qa_filter_sort/sort", d_qa_version_identifier),
                         file.path("d_qa_filter_sort/out", d_qa_version_identifier))
        walk(directories, function(dir) {
          if(!dir.exists(dir)){
            dir.create(dir, recursive = TRUE)
          }
        })
      },
      cue = tar_cue("always"),
      deployment = "main",
    ),
    
    # get the appropriate version date to filter files, just in case there is more
    # than one version
    tar_target(
      name = d_gee_version_identifier,
      command = {
        if (lakeSR_config$run_GEE) {
          b_yml_poi$run_date 
        } else { 
          lakeSR_config$collated_version 
        }
      }
    ),
    
    # get the appropriate date for the qa/filtered files
    tar_target(
      name = d_qa_version_identifier,
      command = lakeSR_config$qa_version
    ), 
    
    tar_target(
      name = d_save_metadata_drive_info,
      command = {
        d_check_dir_structure
        read_csv(paste0("d_qa_filter_sort/out/Landsat_metadata_export_drive_ids_v",
                        d_qa_version_identifier,
                        ".csv"))
      }
    ),
    
    tar_target(
      name = d_save_lakeSR_drive_info,
      command = {
        d_check_dir_structure
        read_csv(paste0("d_qa_filter_sort/out/Landsat_QA_feather_files_drive_ids_v",
                        d_qa_version_identifier,
                        ".csv"))
      }
    ),
    
    # metadata exports are saved to `sort/{qa_version}/`, where the -e- group 
    # reads them
    tar_target(
      name = d_retrieve_metadata_files,
      command = {
        d_check_dir_structure
        retrieve_data(id_df = d_save_metadata_drive_info,
                      local_folder = file.path("d_qa_filter_sort/sort", d_qa_version_identifier),
                      google_email = lakeSR_config$google_email,
                      file_type = ".csv",
                      version_date = d_qa_version_identifier)
      },
      pattern = map(d_save_metadata_drive_info),
      packages = c("tidyverse", "googledrive")
    ),
    
    tar_target(
      name = d_retrieve_lakeSR_files,
      command = {
        d_check_dir_structure
        retrieve_data(id_df = d_save_lakeSR_drive_info,
                      local_folder = file.path("d_qa_filter_sort/out/", d_qa_version_identifier),
                      google_email = lakeSR_config$google_email,
                      file_type = ".feather",
                      version_date = d_qa_version_identifier)
      },
      pattern = map(d_save_lakeSR_drive_info),
      packages = c("tidyverse", "googledrive")
    ), 
    
    # get a list of the metadata exports (same target name as in the
    # `run_QA` branch, so the -e- group can depend on it either way)
    tar_files(
      name = d_Landsat_metadata_formatted,
      command = {
        d_retrieve_metadata_files
        list.files(file.path("d_qa_filter_sort/sort", d_qa_version_identifier), 
                   full.names = TRUE) %>%
          .[grepl(paste0("lakeSR_metadata_.*_export_", d_qa_version_identifier), .)]
      }
    ),
    
    # get a list of the lakeSR files
    tar_files(
      name = d_lakeSR_files,
      command = {
        d_retrieve_lakeSR_files
        # the downloaded files, by name, so that any files made locally for 
        # this version are not also listed
        d_save_lakeSR_drive_info %>% 
          filter(grepl(d_qa_version_identifier, name)) %>% 
          pull(name) %>% 
          file.path("d_qa_filter_sort/out", d_qa_version_identifier, .)
      }
    )
    
  )
  
}

