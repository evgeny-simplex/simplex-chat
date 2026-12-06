{-# LANGUAGE QuasiQuotes #-}

module Simplex.Chat.Store.SQLite.Migrations.M20261206_file_media where

import Database.SQLite.Simple (Query)
import Database.SQLite.Simple.QQ (sql)

m20261206_file_media :: Query
m20261206_file_media =
  [sql|
ALTER TABLE files ADD COLUMN file_media TEXT;
|]

down_m20261206_file_media :: Query
down_m20261206_file_media =
  [sql|
ALTER TABLE files DROP COLUMN file_media;
|]
