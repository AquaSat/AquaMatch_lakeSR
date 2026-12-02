# Source functions for this {targets} list
tar_source("c_collate_Landsat_data/src/")

# Collate data from GEE run -------------

# This {targets} list collates the data from the Google Earth Engine run 
# orchestrated in the {targets} group "b_pull_Landsat_SRST_poi" and creates 
# "stable" files for downstream use: zstd-compressed Parquet files, which are
# sent to Google Drive in admin updates (`share_to_Drive`) and downloaded when
# GEE is not re-run.

if (config::get(config = general_config)$run_GEE) {
  
  c_collate_Landsat_data <- list(
    
    # to make this a bit more efficient and end-user friendly, we collate the
    # Landsat 4/5/7 files separate from the 8/9 and metadata files and save the
    # resulting raw, unfiltered files by Landsat mission group. The resulting
    # collated files are stored in Google Drive, as are their ids, for
    # downstream users to pick up after this point in the workflow.
    
    # Check for folder architecture -------------------------------------------
    
    tar_target(
      name = c_check_dir_structure,
      command = {
        # make directories if needed
        directories = c("c_collate_Landsat_data/down/",
                        "c_collate_Landsat_data/mid/",
                        "c_collate_Landsat_data/out/")
        walk(directories, function(dir) {
          if(!dir.exists(dir)){
            dir.create(dir)
          }
        })
      },
      cue = tar_cue("always"),
      deployment = "main",
    ),
    
    # Get Google Drive Folder Contents ----------------------------------------
    
    tar_target(
      name = c_Drive_folder_contents,
      command = {
        # make sure b group is done
        b_check_for_failed_tasks
        # authorize Google
        drive_auth(email = b_yml_poi$google_email)
        # create the folder path as proj_folder and run_date
        drive_folder = paste0(b_yml_poi$proj_folder, 
                              "_v", 
                              b_yml_poi$run_date)
        # get a list of files in the project file
        drive_ls(path = drive_folder)
      },
      packages = "googledrive",
      deployment = "main"
    ),

    # Download and collate files from Drive ---------------------------------
    
    # set mission groups
    tar_target(
      name = c_mission_groups,
      command = c("LS457", "LS89"),
      deployment = "main"
    ),
    
    # set dswe types
    tar_target(
      name = c_dswe_types,
      command = {
        dswe = NULL
        if (grepl("1", b_yml_poi$DSWE_setting)) {
          dswe = c(dswe, "DSWE1")
        } 
        if (grepl("1a", b_yml_poi$DSWE_setting)) {
          dswe = c(dswe, "DSWE1a")
        } 
        if (grepl("3", b_yml_poi$DSWE_setting)) {
          dswe = c(dswe, "DSWE3")
        } 
        dswe
      },
      deployment = "main"
    ), 
    
    # make target of first two digits of the WRS path - the site data are too
    # large to collate without further subset (especially LS5 and LS7)
    tar_target(
      name = c_WRS_prefix,
      command = unique(str_sub(b_WRS_pathrow_poi, 1, 2))
    ),
    
    # The raw files are downloaded one at a time, their rows are added to the
    # collated files, and each raw file is deleted once read, so the raw files
    # (303 GB for v2026-10-29) are never all on disk at once. Re-running these
    # targets downloads the raw files again. See 
    # c_collate_Landsat_data/src/collate_csvs_from_drive.R.
    
    # metadata files, one collated file per mission group
    tar_target(
      name = c_make_collated_metadata,
      command = collate_metadata_from_drive(drive_contents = c_Drive_folder_contents,
                                            mission_group = c_mission_groups,
                                            yml = b_yml_poi,
                                            depends = c_check_dir_structure),
      packages = c("data.table", "tidyverse", "arrow", "googledrive"),
      pattern = map(c_mission_groups)
    ),
    
    # site files, one collated file per mission, WRS path prefix, and DSWE
    # variant (both DSWE variants are collated from one read of each file)
    tar_target(
      name = c_make_collated_point_files,
      command = collate_sites_from_drive(drive_contents = c_Drive_folder_contents,
                                         mission_group = c_mission_groups,
                                         WRS_prefix = c_WRS_prefix,
                                         dswe = c_dswe_types,
                                         yml = b_yml_poi,
                                         depends = c_check_dir_structure),
      packages = c("data.table", "tidyverse", "arrow", "googledrive"),
      pattern = cross(c_mission_groups, c_WRS_prefix)
    ),
    
    # List collated files ----------------------------------------------------
    
    # get list of collated files (sent to Drive in admin updates)
    tar_files(
      name = c_collated_files,
      command = c(c_make_collated_metadata, c_make_collated_point_files)
    )
    
  )
  
  # Admin updates only: send the collated files to Drive ----------------------
  
  if (config::get(config = general_config)$share_to_Drive) {
    
    c_collate_Landsat_data <- c(c_collate_Landsat_data, list(
      
      tar_target(
        name = c_check_Drive_collated_folder,
        command =  {
          b_check_Drive_parent_folder
          tryCatch({
            drive_auth(b_yml_poi$google_email)
            if (b_yml_poi$parent_folder != "") {
              parent_folder <- file.path("~",
                                       paste0(b_yml_poi$parent_folder, "/"))
              version_path <- file.path("~",
                                        b_yml_poi$parent_folder, 
                                        paste0("collated_raw_v", b_yml_poi$run_date, "/"))
            } else {
              parent_folder <- b_yml_poi$proj_folder
              version_path <- file.path(b_yml_poi$proj_folder, 
                                        paste0("collated_raw_v", b_yml_poi$run_date, "/"))
            }
            drive_ls(version_path)
          }, error = function(e) {
            # if there is an error, check both the 'collated_raw' folder and the 'version'
            # folder
            drive_mkdir(path = parent_folder, name = paste0("collated_raw_v", b_yml_poi$run_date))
          })
          return(version_path)
        },
        packages = "googledrive",
        cue = tar_cue("always")    
      ),
    
      tar_target(
        name = c_send_collated_files_to_drive,
        command = export_single_file(file_path = c_collated_files,
                                     drive_path = c_check_Drive_collated_folder,
                                     google_email = b_yml_poi$google_email),
        packages = c("tidyverse", "googledrive"),
        pattern = c_collated_files
      ),
    
      tar_target(
        name = c_save_collated_drive_info,
        command = {
          drive_ids <- c_send_collated_files_to_drive %>% 
            select(name, id)
          write_csv(drive_ids,
                    paste0("c_collate_Landsat_data/out/raw_collated_files_drive_ids_v",
                           b_yml_poi$run_date,
                           ".csv"))
          drive_ids
        },
        packages = c("tidyverse", "googledrive"),
        deployment = "main"
      )
      
    ))
    
  }
  
} else {
  
  # if not re-collating the GEE pull, set the DSWE types (used in the -d-
  # and -e- groups). The collated files are only needed if the QA steps are run
  # locally (`run_QA`), otherwise the -d- group downloads the QA'd files.
  c_collate_Landsat_data <- list(

    # set dswe types
    tar_target(
      name = c_dswe_types,
      command = {
        dswe = NULL
        if (grepl("1", b_yml_poi$DSWE_setting)) {
          dswe = c(dswe, "DSWE1")
        } 
        if (grepl("1a", b_yml_poi$DSWE_setting)) {
          dswe = c(dswe, "DSWE1a")
        } 
        if (grepl("3", b_yml_poi$DSWE_setting)) {
          dswe = c(dswe, "DSWE3")
        } 
        dswe
      },
      deployment = "main"
    )

  )

  # if running the QA steps locally, grab the drive info, download the collated
  # files and then store the list of files as a target
  if (config::get(config = general_config)$run_QA) {

    c_collate_Landsat_data <- c(c_collate_Landsat_data, list(

      tar_file_read(
        name = c_save_collated_drive_info,
        command = paste0("c_collate_Landsat_data/out/raw_collated_files_drive_ids_v",
                         lakeSR_config$collated_version,
                         ".csv"),
        read = read_csv(!!.x),
        cue = tar_cue("always")
      ),

      tar_target(
        name = c_download_drive_files,
        command = retrieve_data(id_df = c_save_collated_drive_info,
                                local_folder = file.path("c_collate_Landsat_data/mid",
                                                         lakeSR_config$collated_version),
                                google_email = lakeSR_config$google_email,
                                file_type = ".parquet",
                                version_date = lakeSR_config$collated_version),
        packages = c("tidyverse", "arrow", "googledrive"),
        pattern = map(c_save_collated_drive_info)
      ),

      tar_files(
        name = c_collated_files,
        command = {
          c_download_drive_files
          # the downloaded files, by name, so that any collated files made
          # locally for this version are not also listed
          c_save_collated_drive_info %>%
            filter(grepl(lakeSR_config$collated_version, name)) %>%
            pull(name) %>%
            file.path("c_collate_Landsat_data/mid", lakeSR_config$collated_version, .)
        }
      )

    ))

  }

}
