// `unreachable!` in a pub macro's body: the crash callee the parser makes
// for it is looked up in the importing file, not here.
pub macro fail_here!(why) { unreachable!(why) }
