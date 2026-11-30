use krilla::{geom::Size, page::PageSettings, Document};
use krilla_svg::{SurfaceExt, SvgSettings};
use std::cell::RefCell;

fn render(svg: &[u8], font: &[u8]) -> Result<Vec<u8>, String> {
    let mut options = usvg::Options {
        font_family: "IBM Plex Sans".into(),
        ..Default::default()
    };
    options.fontdb_mut().load_font_data(font.to_vec());
    options.fontdb_mut().set_serif_family("IBM Plex Sans");
    let tree = usvg::Tree::from_data(svg, &options).map_err(|e| e.to_string())?;
    let px_to_pt = 72.0 / options.dpi;
    let size = Size::from_wh(tree.size().width() * px_to_pt, tree.size().height() * px_to_pt)
        .ok_or("invalid SVG size")?;

    let mut document = Document::new();
    let mut page = document.start_page_with(
        PageSettings::from_wh(size.width(), size.height()).ok_or("invalid PDF size")?,
    );
    let mut surface = page.surface();
    surface
        .draw_svg(&tree, size, SvgSettings::default())
        .ok_or("could not render profile")?;
    surface.finish();
    page.finish();
    document.finish().map_err(|e| format!("{e:?}"))
}

// The Worker writes the two inputs in WASM memory, then copies the result before the next call.
thread_local! {
    static INPUT: RefCell<[Vec<u8>; 2]> = const { RefCell::new([Vec::new(), Vec::new()]) };
    static OUTPUT: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

#[no_mangle]
pub extern "C" fn input_ptr(slot: usize, len: usize) -> *mut u8 {
    INPUT.with_borrow_mut(|inputs| {
        inputs[slot].resize(len, 0);
        inputs[slot].as_mut_ptr()
    })
}

#[no_mangle]
pub extern "C" fn convert() -> u32 {
    let result = INPUT.with_borrow(|[svg, ttf]| render(svg, ttf));
    OUTPUT.with_borrow_mut(|output| match result {
        Ok(pdf) => {
            *output = pdf;
            1
        }
        Err(error) => {
            *output = error.into_bytes();
            0
        }
    })
}

#[no_mangle]
pub extern "C" fn output_ptr() -> *const u8 {
    OUTPUT.with_borrow(|bytes| bytes.as_ptr())
}

#[no_mangle]
pub extern "C" fn output_len() -> usize {
    OUTPUT.with_borrow(|bytes| bytes.len())
}
