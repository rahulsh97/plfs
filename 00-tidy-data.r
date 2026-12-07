# Maintainer script: build the local database from official MoSPI downloads.
# Put each year's files (unzipped, or the .zip itself) in data-raw/<year>, for example data-raw/202324.
# data-raw/ and the database are git-ignored: never commit microdata (MoSPI terms of use).
devtools::load_all()
res <- plfs_build("data-raw")
print(res[res$status != "pass", ])
