{
module Main (main) where
}

%wrapper "basic"

tokens :-
  $white+ ;
  [a-z]+ { id }

{
main :: IO ()
main = print (alexScanTokens "one two three")
}
