// SPDX-License-Identifier: MIT
#import "QLRSliderValueCell.h"

// The framework's slider row is 44 points tall; the button that opens the number
// field sits over the value the slider shows, at the right-hand end of the row.
static const CGFloat QLRSliderValueCellHeight = 44.0;

@interface QLRSliderValueCell ()
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UIButton *valueButton;
@property (nonatomic, assign) double low;
@property (nonatomic, assign) double high;
@property (nonatomic, copy) NSString *unit;
@property (nonatomic, copy) void (^changed)(double value);
// The value the cell was last told to show. It is kept because drawing the
// slider again reconfigures the value button, and the button has to hand the
// field the value to start from.
@property (nonatomic, assign) double current;
@end

@implementation QLRSliderValueCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self == nil) {
        return nil;
    }
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _slider = [[UISlider alloc] initWithFrame:CGRectZero];
    _slider.continuous = YES;
    [_slider addTarget:self action:@selector(sliderMoved:) forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:_slider];

    _valueButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _valueButton.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:16.0 weight:UIFontWeightRegular];
    [_valueButton setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    _valueButton.layer.cornerRadius = 8.0;
    _valueButton.layer.cornerCurve = kCACornerCurveContinuous;
    _valueButton.backgroundColor = [UIColor tertiarySystemFillColor];
    _valueButton.accessibilityHint = @"点一下可以直接输入数值";
    [_valueButton addTarget:self action:@selector(beginTyping) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_valueButton];

    return self;
}

- (void)configureWithValue:(double)value
                       low:(double)low
                      high:(double)high
                      unit:(NSString *)unit
                   changed:(void (^)(double value))changed {
    self.low = low;
    self.high = MAX(high, low);
    self.unit = unit.length > 0 ? unit : @"";
    self.changed = changed;
    self.current = MIN(MAX(value, self.low), self.high);
    self.slider.minimumValue = (float)self.low;
    self.slider.maximumValue = (float)self.high;
    self.slider.value = (float)self.current;
    [self refreshValueButton];
}

- (void)refreshValueButton {
    NSString *number = [NSString stringWithFormat:@"%.0f", self.current];
    NSString *title = self.unit.length > 0 ? [number stringByAppendingString:self.unit] : number;
    [self.valueButton setTitle:title forState:UIControlStateNormal];
    self.valueButton.accessibilityLabel = [NSString stringWithFormat:@"当前数值 %@", number];
}

/// The row's number, as every page of this bundle shows it: whole points, never
/// a fraction and never a raw stored number.
- (double)clamped:(double)value {
    return MIN(MAX(round(value), self.low), self.high);
}

- (void)sliderMoved:(UISlider *)slider {
    double value = [self clamped:(double)slider.value];
    self.current = value;
    [self refreshValueButton];
    if (self.changed != nil) {
        self.changed(value);
    }
}

#pragma mark - Typing

/// Turns the value the slider shows into an editable field with the same text
/// in it, so a tap either retypes the number or, tapped again, opens the
/// keyboard for it.
- (void)beginTyping {
    NSString *text = [NSString stringWithFormat:@"%.0f", self.current];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"直接输入数值"
                                                                   message:[NSString stringWithFormat:@"范围 %.0f–%.0f",
                                                                            self.low, self.high]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = text;
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.textAlignment = NSTextAlignmentCenter;
        field.delegate = self;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak QLRSliderValueCell *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf commitText:alert.textFields.firstObject.text];
    }]];
    [self presentAlert:alert];
}

- (void)presentAlert:(UIAlertController *)alert {
    UIViewController *top = [self topViewController];
    if (top == nil) {
        return;
    }
    // The keyboard does not cover the field of an alert: it is small and sits in
    // the middle of the screen, which is why the number is typed here rather than
    // in the row itself.
    [top presentViewController:alert animated:YES completion:nil];
}

- (UIViewController *)topViewController {
    UIResponder *responder = self;
    while (responder != nil) {
        if ([responder isKindOfClass:[UIViewController class]]) {
            UIViewController *controller = (UIViewController *)responder;
            UIViewController *presented = controller;
            while (presented.presentedViewController != nil) {
                presented = presented.presentedViewController;
            }
            return presented;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

/// The number the field holds, stored through the row's block. Text with no
/// digits in it changes nothing.
- (void)commitText:(NSString *)text {
    NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    NSRange range = [text rangeOfCharacterFromSet:digits];
    if (text.length == 0 || range.location == NSNotFound) {
        return;
    }
    double value = [self clamped:text.doubleValue];
    self.current = value;
    self.slider.value = (float)value;
    [self refreshValueButton];
    if (self.changed != nil) {
        self.changed(value);
    }
}

- (BOOL)textField:(UITextField *)textField
    shouldChangeCharactersInRange:(NSRange)range
                replacementString:(NSString *)string {
    if (string.length == 0) {
        return YES;
    }
    BOOL digitsOnly = [string rangeOfCharacterFromSet:
        [[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
    return digitsOnly;
}

#pragma mark - Layout

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    BOOL inCell = width > 0.0;

    // The title keeps its own place at the left, as in every other row of the
    // pane; the slider runs from after it to the number.
    CGRect titleFrame = CGRectZero;
    if (self.textLabel != nil && inCell) {
        // A first pass with no width would otherwise leave the title hidden for
        // the life of the cell: it is shown again here, every time.
        self.textLabel.hidden = NO;
        CGSize titleSize = [self.textLabel sizeThatFits:CGSizeMake(width, QLRSliderValueCellHeight)];
        titleFrame = CGRectMake(0.0, 0.0, titleSize.width, titleSize.height);
        CGFloat limit = width * 0.5;
        titleFrame.size.width = MIN(titleFrame.size.width, limit);
        titleFrame.origin = CGPointMake(16.0, (QLRSliderValueCellHeight - titleFrame.size.height) / 2.0);
        self.textLabel.frame = titleFrame;
    } else {
        self.textLabel.hidden = YES;
    }

    CGFloat valueWidth = 64.0;
    CGFloat valueX = width - 16.0 - valueWidth;
    self.valueButton.frame = CGRectMake(valueX, (QLRSliderValueCellHeight - 30.0) / 2.0, valueWidth, 30.0);

    CGFloat sliderX = CGRectGetMaxX(titleFrame) + 12.0;
    CGFloat sliderWidth = MAX(60.0, valueX - 8.0 - sliderX);
    self.slider.frame = CGRectMake(sliderX, (QLRSliderValueCellHeight - 31.0) / 2.0, sliderWidth, 31.0);

    // The table sizes the row itself: a cell that reports a frame here is not
    // asked for a height.
    CGRect frame = self.frame;
    frame.size.height = QLRSliderValueCellHeight;
    self.frame = frame;
}

@end
