use crate::checkout;
use wc_nav::passages;

#[test]
fn passages_synthetic_and_shipped() {
    let root = checkout();
    let n = passages::check_all(&root, false).expect("passages check failed");
    assert!(n > 0);
}
