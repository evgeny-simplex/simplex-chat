{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE QuasiQuotes #-}

module Simplex.Chat.Store.Postgres.Migrations.M20261206_file_media where

import Data.Text (Text)
import Text.RawString.QQ (r)

m20261206_file_media :: Text
m20261206_file_media =
  [r|
ALTER TABLE files ADD COLUMN file_media TEXT;
|]

down_m20261206_file_media :: Text
down_m20261206_file_media =
  [r|
ALTER TABLE files DROP COLUMN file_media;
|]
