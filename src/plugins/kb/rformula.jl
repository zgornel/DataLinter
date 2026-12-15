# Interesting article here: https://www.datacamp.com/tutorial/r-formula-tutorial#
module RFormulaParser
using Automa
const re = Automa.RegExp

@enum FormulaToken begin
    ERROR
    WHITESPACE
    TILDE
    PLUS
    MINUS
    STAR
    SLASH
    COLON
    NAMESPACE
    CARET
    PIPE
    LPAREN
    RPAREN
    COMMA
    EQUALS
    OPERATOR
    SPECIAL_OP
    STRING
    NUMBER
    IDENTIFIER
    BACKTICKED_ID
end

# Regex patterns for R formula tokens
# (whitespace is skipped in extraction; all other tokens ensure complete coverage)
ws = re"[ \t\n\r\f]+"
tilde = re"~"
plus = re"\+"
minus = re"-"
star = re"\*"
slash = re"/"
colon = re":"
namespace = re"::" | re":::"            # pkg::fun, pkg:::fun
caret = re"\^"
pipe = re"\|"
lparen = re"\("
rparen = re"\)"
comma = re","
equals = re"="                          # argument assignment, e.g. poly(x, degree=2)
operator = re"==" | re"!=" | re"<=" | re">=" | re"<" | re">" | re"!" | re"&" | re"&&" | re"\|\|"
special_op = re"%[^%]*%"                # %in%, %%, %/%, ...

# String literals, single or double quoted, with backslash escapes
backslash = re.parse("\\\\")
quoted(q) = re.cat(q, re.rep(re.diff(re.any(), re.parse("[$q\\\\]")) | re.cat(backslash, re.any())), q)
string_literal = quoted('"') | quoted('\'')

dec = re"[-+]?[0-9]+"
hex = re"[-+]?0[xX][0-9A-Fa-f]+"
prefloat = re"[-+]?([0-9]+\.[0-9]*|[0-9]*\.[0-9]+)"
float = prefloat | ((prefloat | re"[-+]?[0-9]+") * re"[eE][-+]?[0-9]+")
# Optional integer (2L) or imaginary (2i) suffix
number = (dec | hex | float) * re.opt(re"[Li]")

# R identifiers (per R language rules)
#   - Start with letter or .
#   - If starts with ., second character cannot be a digit
#   - Subsequent characters: letters, digits, ., _
#   - Lone "." is valid (means "all variables" in formulas)
id_start_letter = re"[a-zA-Z]" * re"[a-zA-Z0-9._]*"
id_start_dot = re"\.[a-zA-Z._]" * re"[a-zA-Z0-9._]*"
id_lone_dot = re"\."
identifier = id_start_letter | id_start_dot | id_lone_dot

# Backticked identifiers (non-syntactic names, e.g. `odd name`)
# Supports simple cases; escaped backticks are rare in formulas
backticked = re"`([^`]+)`"

# Token list – order matters for longest-match and tie-breaking
# (identifiers and numbers appear after operators so longest match wins, e.g. "x1" > "x")
tokens = [
    WHITESPACE => ws,
    TILDE => tilde,
    PLUS => plus,
    MINUS => minus,
    STAR => star,
    SLASH => slash,
    COLON => colon,
    NAMESPACE => namespace,
    CARET => caret,
    PIPE => pipe,
    LPAREN => lparen,
    RPAREN => rparen,
    COMMA => comma,
    EQUALS => equals,
    OPERATOR => operator,
    SPECIAL_OP => special_op,
    STRING => string_literal,
    NUMBER => number,
    IDENTIFIER => identifier,
    BACKTICKED_ID => backticked,
]

# Generate the tokenizer (uses the official Automa API)
make_tokenizer((ERROR, tokens)) |> eval

# R reserved words and constants: never variables unless backticked
const R_RESERVED = Set(
    [
        "if", "else", "repeat", "while", "function", "for", "in", "next", "break",
        "TRUE", "FALSE", "NULL", "Inf", "NaN", "NA",
        "NA_integer_", "NA_real_", "NA_complex_", "NA_character_",
    ]
)

"""
	extract_identifiers(formula::AbstractString) -> Vector{String}

Returns **only the variable names** from an R formula.
- Function names (I(), factor(), log(), poly(), …) are excluded.
- Argument names (`degree` in `poly(x, degree=2)`) are excluded.
- Package names and namespaced objects (`splines` and `ns` in `splines::ns(x)`) are excluded.
- String and numeric literals (`"cs"`, `2L`), R constants (`TRUE`, `NA`, …)
  and special operators (`%in%`) are excluded.
- The special placeholder `.` is included to match all variables.
- Backticked names are included (backticks removed).
- Duplicates are removed.
"""
function extract_identifiers(formula::AbstractString)::Vector{String}
    tokens_list = filter(t -> t[3] != WHITESPACE, collect(tokenize(FormulaToken, formula)))
    vars = String[]
    n = length(tokens_list)
    for i in 1:n
        pos, len, tok = tokens_list[i]
        tok == IDENTIFIER || tok == BACKTICKED_ID || continue
        # Extract the name (strip backticks for BACKTICKED_ID)
        name = tok == IDENTIFIER ?
            SubString(formula, pos, pos + len - 1) :
            SubString(formula, pos + 1, pos + len - 2)
        tok == IDENTIFIER && name in R_RESERVED && continue
        next_tok = i < n ? tokens_list[i + 1][3] : nothing
        prev_tok = i > 1 ? tokens_list[i - 1][3] : nothing
        # Function call, argument name or package name
        next_tok in (LPAREN, EQUALS, NAMESPACE) && continue
        # Object accessed through a namespace, e.g. base::pi
        prev_tok == NAMESPACE && continue
        push!(vars, String(name))
    end
    return unique(vars)
end
end  # module
