//! 錄音提示（HUD）的位置：五選一，依螢幕可用區域計算，貼齊所選角落。
use serde::{Deserialize, Serialize};

pub const WIDTH: f64 = 350.0;
pub const HEIGHT: f64 = 90.0;
/// 與可用區域邊緣的固定邊距（邏輯點）。
pub const MARGIN: f64 = 16.0;

#[derive(Clone, Copy, Default, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HudPosition {
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
    #[default]
    BottomCenter,
}

/// `area` 為可用區域 (x, y, 寬, 高)，`scale` 為該螢幕縮放；皆為實體像素，原點在左上，可為負值。
pub fn origin(position: HudPosition, area: (i32, i32, u32, u32), scale: f64) -> (i32, i32) {
    let (x, y, width, height) = area;
    let (w, h, m) = (
        (WIDTH * scale).round() as i32,
        (HEIGHT * scale).round() as i32,
        (MARGIN * scale).round() as i32,
    );
    let (right, bottom) = (x + width as i32 - w - m, y + height as i32 - h - m);
    match position {
        HudPosition::TopLeft => (x + m, y + m),
        HudPosition::TopRight => (right, y + m),
        HudPosition::BottomLeft => (x + m, bottom),
        HudPosition::BottomRight => (right, bottom),
        HudPosition::BottomCenter => (x + (width as i32 - w) / 2, bottom),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use HudPosition::*;

    #[test]
    fn five_positions_on_a_1x_screen_with_menu_bar_and_dock() {
        // 1440x900，選單列 24 在上、Dock 70 在下：可用區域 y=24、高 806。
        let area = (0, 24, 1440, 806);
        assert_eq!(origin(TopLeft, area, 1.0), (16, 40));
        assert_eq!(origin(TopRight, area, 1.0), (1440 - 350 - 16, 40));
        assert_eq!(origin(BottomLeft, area, 1.0), (16, 24 + 806 - 90 - 16));
        assert_eq!(origin(BottomRight, area, 1.0), (1074, 724));
        assert_eq!(origin(BottomCenter, area, 1.0), (545, 724));
    }

    #[test]
    fn retina_scale_doubles_size_and_margin() {
        let area = (0, 76, 3024, 1832);
        assert_eq!(origin(TopLeft, area, 2.0), (32, 108));
        assert_eq!(origin(TopRight, area, 2.0), (3024 - 700 - 32, 108));
        assert_eq!(origin(BottomRight, area, 2.0), (2292, 76 + 1832 - 180 - 32));
        assert_eq!(origin(BottomCenter, area, 2.0), ((3024 - 700) / 2, 1696));
    }

    #[test]
    fn secondary_screens_with_offset_or_negative_origin() {
        // 主螢幕左側（x 為負）、上方（y 為負）、右側各一台。
        let left = (-1920, 0, 1920, 1055);
        assert_eq!(origin(TopLeft, left, 1.0), (-1904, 16));
        assert_eq!(origin(BottomRight, left, 1.0), (-366, 949));
        let above = (-200, -1080, 1920, 1080);
        assert_eq!(origin(TopLeft, above, 1.0), (-184, -1064));
        assert_eq!(origin(BottomCenter, above, 1.0), (585, -106));
        let right = (1440, -300, 2560, 1400);
        assert_eq!(origin(TopRight, right, 1.5), (1440 + 2560 - 525 - 24, -276));
        assert_eq!(
            origin(BottomLeft, right, 1.5),
            (1464, -300 + 1400 - 135 - 24)
        );
    }

    #[test]
    fn default_is_bottom_center_and_old_files_without_the_field_keep_it() {
        assert_eq!(HudPosition::default(), BottomCenter);
        let s: crate::model::Settings = serde_json::from_str(r#"{"mode":"raw"}"#).unwrap();
        assert_eq!(s.hud_position, BottomCenter);
        let s: crate::model::Settings =
            serde_json::from_str(r#"{"hud_position":"top_right"}"#).unwrap();
        assert_eq!(s.hud_position, TopRight);
        assert!(serde_json::from_str::<crate::model::Settings>(r#"{"hud_position":"x"}"#).is_err());
    }
}
