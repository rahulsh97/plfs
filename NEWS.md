# plfs 0.1.0

* New local workflow: `plfs_import()`, `plfs_build()` and `plfs_connect()` build the database from official MoSPI files downloaded by the user. No microdata are hosted or downloaded.
* `plfs_sources()` gives the official catalogue and download link for every supported year.
* `plfs_validate()` checks record counts against DDI metadata, duplicates and identifiers, survey weights, empty columns and column changes across years.
* Variable and value labels and DDI record counts are stored in `_variables`, `_value_labels` and `_files`.
* Synthetic example files and database (`plfs_example_files()`, `plfs_example_db()`) for testing without microdata.
* `plfs_download()` now explains that no database release exists and points to the local workflow.
* Requires R >= 4.0.0 (`tools::R_user_dir()`).
