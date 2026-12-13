//! Single-pointer mapping. Buttons interrupt the stick, which resumes from
//! its origin once all held buttons have been released.
#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Default)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

impl Point {
    fn clipped(self) -> Self {
        Self {
            x: self.x.clamp(0.01, 0.99),
            y: self.y.clamp(0.01, 0.99),
        }
    }
}

#[repr(C)]
#[derive(Copy, Clone, Default)]
pub struct Pointer {
    pub at: Point,
    pub owner: u32,
    pub event: u32,
}

const IDLE: u32 = 0;
const DOWN: u32 = 1;
const DRAG: u32 = 2;
const UP: u32 = 3;
const STICK: u32 = 7;

impl Pointer {
    fn advance(mut self, buttons: u32, axis: Point, targets: &[Point; 7], radius: Point) -> Self {
        let strength = axis.x.hypot(axis.y);
        let owner = if (buttons & 63) != 0 {
            buttons.trailing_zeros() + 1
        } else if strength > 0.18 {
            STICK
        } else {
            0
        };
        self.event = IDLE;
        if owner != self.owner {
            if self.owner != 0 {
                self.event = UP;
                self.owner = 0;
            } else {
                self.at = targets[(owner - 1) as usize].clipped();
                self.owner = owner;
                self.event = DOWN;
            }
        } else if owner == STICK {
            let center = targets[6];
            let scale = ((strength - 0.18) / 0.82).min(1.) / strength;
            let next = Point {
                x: center.x + axis.x * scale * radius.x,
                y: center.y + axis.y * scale * radius.y,
            }
            .clipped();
            if next != self.at {
                self.at = next;
                self.event = DRAG;
            }
        }
        self
    }
}

/// # Safety
/// `targets` must point to seven initialized, immutable points for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oi_step(
    previous: Pointer,
    buttons: u32,
    axis: Point,
    targets: *const [Point; 7],
    radius: Point,
) -> Pointer {
    previous.advance(buttons, axis, unsafe { &*targets }, radius)
}

#[cfg(test)]
mod tests {
    use super::*;
    const ZERO: Point = Point { x: 0., y: 0. };
    const R: Point = Point { x: 0.1, y: 0.2 };
    const TARGETS: [Point; 7] = [Point { x: 0.5, y: 0.5 }; 7];

    #[test]
    fn held_button_and_focus_loss() {
        for i in 0..6 {
            let mut targets = TARGETS;
            targets[i].x = 0.8;
            let down = Pointer::default().advance(1 << i, ZERO, &targets, R);
            assert_eq!((down.event, down.at.x), (DOWN, 0.8));
            let hold = down.advance(1 << i, ZERO, &targets, R);
            assert_eq!(hold.event, IDLE);
            let release = hold.advance(0, ZERO, &targets, R);
            assert_eq!((release.event, release.at), (UP, down.at));
            assert_eq!(release.advance(0, ZERO, &targets, R).event, IDLE);
        }
    }

    #[test]
    fn analog_dead_zone_diagonal_and_priority() {
        let stick = Point { x: 1., y: -1. };
        let start = Pointer::default().advance(0, Point { x: 0.15, y: 0. }, &TARGETS, R);
        assert_eq!(start.event, IDLE);
        let down = start.advance(0, stick, &TARGETS, R);
        assert_eq!((down.event, down.at), (DOWN, TARGETS[6]));
        let drag = down.advance(0, stick, &TARGETS, R);
        assert_eq!(drag.event, DRAG);
        assert!((drag.at.x - 0.57071).abs() < 0.00001 && (drag.at.y - 0.35858).abs() < 0.00001);
        let end = drag.advance(1, stick, &TARGETS, R);
        assert_eq!(end.event, UP);
        let button = end.advance(1, stick, &TARGETS, R);
        assert_eq!((button.event, button.owner), (DOWN, 1));
        let resumed = button
            .advance(0, stick, &TARGETS, R)
            .advance(0, stick, &TARGETS, R);
        assert_eq!((resumed.event, resumed.owner), (DOWN, STICK));
    }
}
