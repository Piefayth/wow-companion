use image::RgbImage;
use std::{io, path::PathBuf, process::Command, time::Duration};
use wow_companion_settings as settings;

const N: u32 = 24;
const STEP: f64 = 12.37;

#[derive(Default, Debug, PartialEq)]
struct Count {
    lines: usize,
    missing: usize,
    wide: usize,
}

fn count(image: &RgbImage, left: f64, top: f64, unit: f64, column: u32) -> io::Result<Count> {
    let mut out = Count::default();
    let cx = left + 3.3 * unit;
    let cy = top + (3.7 - 0.37) * unit;
    let c = column as f64;
    let border = [column == 0, column == 1, false];
    let mut tally = |x: i32, y: i32, dx: i32, dy: i32, color: [bool; 3]| -> io::Result<()> {
        let mut pixels = 0;
        for d in -3..=3 {
            let pixel = image
                .get_pixel_checked((x + dx * d) as u32, (y + dy * d) as u32)
                .ok_or_else(|| io::Error::other("probe extends beyond game client"))?;
            if pixel
                .0
                .into_iter()
                .zip(color)
                .all(|(p, on)| if on { p > 200 } else { p < 80 })
            {
                pixels += 1
            }
        }
        out.lines += 1;
        out.missing += usize::from(pixels == 0);
        out.wide += usize::from(pixels > 1);
        Ok(())
    };
    for k in 1..=N {
        let y = cy + (2. + f64::from(k - 1) * STEP) * unit;
        let ix = cx + (100. + c * 30. + f64::from(k) * 0.11) * unit;
        let iy = y + 5. * unit;
        let half = 4. * unit - 0.5;
        let x = cx + (2. + c * 40.) * unit;
        let h = (7.3 + f64::from(k % 5) * 0.31) * unit;
        for (mx, my, w, h, color) in [
            (x + 17. * unit, y + h / 2., 17. * unit, h / 2., border),
            (ix, iy, half, half, [true, true, false]),
        ] {
            for sign in [-1., 1.] {
                tally(
                    mx as i32,
                    (my + sign * h).round_ties_even() as i32,
                    0,
                    1,
                    color,
                )?;
                tally(
                    (mx + sign * w).round_ties_even() as i32,
                    my as i32,
                    1,
                    0,
                    color,
                )?;
            }
        }
        let ry = y + (6.1 + f64::from(k % 7) * 0.23) * unit;
        tally(
            (cx + (158. + 20. * c) * unit) as i32,
            ry.round_ties_even() as i32,
            0,
            1,
            [border[0], border[1], true],
        )?;
    }
    Ok(out)
}

pub(crate) fn hairlines(args: &[String]) -> io::Result<()> {
    crate::conversation::Mode::Dev.require(&settings::Settings::read()?)?;
    let keep = match args {
        [] => None,
        [flag, path] if flag == "--keep" => Some(PathBuf::from(path)),
        _ => return Err(io::Error::other("expected hairlines [--keep shot.png]")),
    };
    let code = format!("local N,STEP={N},{STEP}\n{}", include_str!("hairlines.lua"));
    let answer = crate::strip::send(code, None)?;
    let fields = answer
        .split_whitespace()
        .map(str::parse::<f64>)
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| io::Error::other(answer.clone()))?;
    let &[left, top, unit, w, h] = fields.as_slice() else {
        return Err(io::Error::other(answer));
    };
    std::thread::sleep(Duration::from_millis(1200));
    let path = keep.clone().unwrap_or_else(|| {
        std::env::temp_dir().join(format!("wc-hairlines-{}.png", std::process::id()))
    });
    let mut cmd = Command::new("powershell.exe");
    cmd.args(["-NoProfile", "-NonInteractive", "-File"])
        .arg(settings::home().join("tools/shot.ps1"))
        .arg("-OutFile")
        .arg(&path);
    let status = settings::platform::background(&mut cmd).status()?;
    if !status.success() {
        return Err(io::Error::other("WoW capture failed"));
    }
    let image = image::open(&path);
    if keep.is_none() {
        std::fs::remove_file(path)?
    }
    let image = image.map_err(io::Error::other)?.into_rgb8();
    if image.dimensions() != (w as u32, h as u32) {
        return Err(io::Error::other("WoW client size changed"));
    }
    let ours = count(&image, left, top, unit, 0)?;
    let snapped = count(&image, left, top, unit, 1)?;
    println!("unsnapped {ours:?}\nsnapped {snapped:?}");
    if ours.missing + ours.wide != 0 {
        return Err(io::Error::other("missing or wide hairlines"));
    }
    Ok(())
}

#[test]
fn scan_counts_absent_single_and_double_pixel_edges() -> io::Result<()> {
    let mut image = RgbImage::new(420, 660);
    let measure = |image: &RgbImage| count(image, 0., 0., 2., 0);
    let n = 9 * N as usize;
    assert_eq!(
        measure(&image)?,
        Count {
            lines: n,
            missing: n,
            wide: 0
        }
    );
    image.put_pixel(44, 11, image::Rgb([255, 0, 0]));
    assert_eq!(
        measure(&image)?,
        Count {
            lines: n,
            missing: n - 1,
            wide: 0
        }
    );
    image.put_pixel(44, 12, image::Rgb([255, 0, 0]));
    assert_eq!(
        measure(&image)?,
        Count {
            lines: n,
            missing: n - 1,
            wide: 1
        }
    );
    assert!(measure(&RgbImage::new(1, 1)).is_err());
    Ok(())
}
