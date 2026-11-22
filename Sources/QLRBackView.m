// SPDX-License-Identifier: MIT
#import "QLRBackView.h"

#import <QuartzCore/QuartzCore.h>

// The capsule is the part that says "the edge is being dragged"; it grows out of
// the edge with the pull. The chevron rides inside it and points inward.
static const CGFloat QLRCapsuleHeight = 104.0;
static const CGFloat QLRCapsuleMinWidth = 7.0;
static const CGFloat QLRCapsuleMaxWidth = 46.0;
static const CGFloat QLRCapsuleMargin = 10.0;
static const CGFloat QLRChevronHalfHeight = 10.0;
static const CGFloat QLRChevronHalfWidth = 5.0;

@implementation QLRBackView {
    CAShapeLayer *_capsule;
    CAShapeLayer *_chevron;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.hidden = YES;

        _capsule = [CAShapeLayer layer];
        _capsule.fillColor = [UIColor whiteColor].CGColor;
        _capsule.opacity = 0;
        [self.layer addSublayer:_capsule];

        _chevron = [CAShapeLayer layer];
        _chevron.fillColor = [UIColor clearColor].CGColor;
        _chevron.strokeColor = [UIColor whiteColor].CGColor;
        _chevron.lineWidth = 3.4;
        _chevron.lineCap = kCALineCapRound;
        _chevron.lineJoin = kCALineJoinRound;
        _chevron.opacity = 0;
        [self.layer addSublayer:_chevron];
    }
    return self;
}

- (void)updateWithProgress:(CGFloat)progress
                     point:(CGPoint)point
                  fromLeft:(BOOL)left
                     armed:(BOOL)armed {
    CGFloat clamped = MAX(0.0, MIN(1.0, progress));
    if (clamped <= 0.02 || CGRectIsEmpty(self.bounds)) {
        [self reset];
        return;
    }
    // The arrow has to be readable from the first few points of pull, so it takes
    // the square root of the progress: half the capsule at a quarter of the way.
    CGFloat eased = sqrt(clamped);

    CGRect bounds = self.bounds;
    CGFloat width = QLRCapsuleMinWidth + (QLRCapsuleMaxWidth - QLRCapsuleMinWidth) * eased;
    CGFloat height = QLRCapsuleHeight * (0.62 + 0.38 * eased);
    CGFloat midY = point.y;
    midY = MAX(height / 2 + QLRCapsuleMargin, midY);
    midY = MIN(CGRectGetHeight(bounds) - height / 2 - QLRCapsuleMargin, midY);
    CGFloat midX = left ? width / 2 : CGRectGetWidth(bounds) - width / 2;

    CGRect capsule = CGRectMake(midX - width / 2, midY - height / 2, width, height);
    UIBezierPath *capsulePath = [UIBezierPath bezierPathWithRoundedRect:capsule
                                                      cornerRadius:width / 2];

    // The chevron points where the finger has to keep going: right for the left
    // edge, left for the right edge.
    CGFloat scale = 0.72 + 0.32 * eased;
    CGFloat dx = QLRChevronHalfWidth * scale;
    CGFloat dy = QLRChevronHalfHeight * scale;
    CGFloat tip = left ? dx : -dx;
    UIBezierPath *chevronPath = [UIBezierPath bezierPath];
    [chevronPath moveToPoint:CGPointMake(midX - tip, midY - dy)];
    [chevronPath addLineToPoint:CGPointMake(midX + tip, midY)];
    [chevronPath addLineToPoint:CGPointMake(midX - tip, midY + dy)];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.hidden = NO;
    _capsule.path = capsulePath.CGPath;
    _capsule.opacity = (float)(0.08 + 0.26 * eased + (armed ? 0.22 : 0.0));
    _chevron.path = chevronPath.CGPath;
    _chevron.lineWidth = 3.0 + 0.8 * eased;
    _chevron.opacity = armed ? 1.0 : (float)(0.42 + 0.5 * eased);
    [CATransaction commit];
}

- (void)reset {
    if (self.hidden && _capsule.opacity == 0 && _chevron.opacity == 0) {
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _capsule.opacity = 0;
    _chevron.opacity = 0;
    self.hidden = YES;
    [CATransaction commit];
}

@end