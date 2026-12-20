//! Every simulator test records inside its CPU ticket, including early returns.
use proc_macro::{Delimiter, Group, TokenStream, TokenTree};

#[proc_macro_attribute]
pub fn test(args: TokenStream, item: TokenStream) -> TokenStream {
    assert!(args.is_empty());
    let mut tokens: Vec<_> = item.into_iter().collect();
    let Some(TokenTree::Group(body)) = tokens.pop() else { panic!("missing test body") };
    let name = tokens.windows(2).find(|w| w[0].to_string() == "fn").unwrap()[1].to_string();
    let mut inner: TokenStream = format!(
        "let _record = ::wowsim_core::record::test(concat!(module_path!(), \"::{name}\"));"
    ).parse().unwrap();
    inner.extend(body.stream());
    tokens.push(TokenTree::Group(Group::new(Delimiter::Brace, inner)));
    let mut out: TokenStream = "#[::wc_tickets::test]".parse().unwrap();
    out.extend(tokens);
    out
}
