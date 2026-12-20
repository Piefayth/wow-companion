//! `wc_tickets::test`, which every test crate's root imports over the built-in `#[test]`
//! (`#[macro_use] extern crate wc_tickets;`): the built-in test, whose body first takes one CPU
//! ticket (`wc_tickets::gate`) and holds it until the test ends, however it ends.
use proc_macro::{Delimiter, Group, TokenStream, TokenTree};

#[proc_macro_attribute]
pub fn test(args: TokenStream, item: TokenStream) -> TokenStream {
    if !args.is_empty() {
        return "::core::compile_error!(\"#[test] takes no arguments\");".parse().unwrap();
    }
    let mut tokens: Vec<TokenTree> = item.into_iter().collect();
    let Some(TokenTree::Group(body)) = tokens.pop().filter(|t| matches!(t, TokenTree::Group(g) if g.delimiter() == Delimiter::Brace)) else {
        return "::core::compile_error!(\"#[test] goes on a function with a body\");".parse().unwrap();
    };
    let mut held: TokenStream = "let __wc_tickets_held = ::wc_tickets::gate::test();".parse().unwrap();
    held.extend(body.stream());
    tokens.push(TokenTree::Group(Group::new(Delimiter::Brace, held)));
    let mut out: TokenStream = "#[::core::prelude::v1::test]".parse().unwrap();
    out.extend(tokens);
    out
}
