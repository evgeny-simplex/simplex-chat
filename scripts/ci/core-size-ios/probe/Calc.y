{
module Main (main) where
}

%name calc
%tokentype { Char }
%error { parseError }

%token
  'n' { 'n' }
  '+' { '+' }
  '*' { '*' }

%left '+'
%left '*'

%%

E : E '+' E { $1 + $3 }
  | E '*' E { $1 * $3 }
  | 'n' { 1 :: Int }

{
parseError :: [Char] -> a
parseError _ = error "parse error"

main :: IO ()
main = print (calc "n+n*n")
}
