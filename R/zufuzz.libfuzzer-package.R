#' @keywords internal
"_PACKAGE"

## usethis namespace: start
## usethis namespace: end

# zufuzz must be loaded before the bridge asks R_GetCCallable() for its
# counter region; Depends attaches it, and this import is what makes the
# namespace dependency explicit when zufuzz.libfuzzer is loaded unattached.
# fuzz() is the generic whose in-process method Stage E1 adds.
#' @importFrom zufuzz fuzz
NULL
