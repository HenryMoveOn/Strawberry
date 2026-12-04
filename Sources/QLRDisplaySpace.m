// SPDX-License-Identifier: MIT
#import "QLRDisplaySpace.h"

#include <math.h>

CGRect QLRDisplayBounds(void) {
    return [UIScreen mainScreen].coordinateSpace.bounds;
}

BOOL QLRDisplayIsLandscape(void) {
    CGRect bounds = QLRDisplayBounds();
    return bounds.size.width > bounds.size.height;
}

CGAffineTransform QLRViewToScreenTransform(UIView *view) {
    id<UICoordinateSpace> screen = [UIScreen mainScreen].coordinateSpace;
    if (view == nil || screen == nil) {
        return CGAffineTransformIdentity;
    }
    CGRect own = view.bounds;
    if (CGRectIsEmpty(own)) {
        return CGAffineTransformIdentity;
    }
    CGFloat width = MAX(own.size.width, 1.0);
    CGFloat height = MAX(own.size.height, 1.0);
    CGPoint origin = [view convertPoint:own.origin toCoordinateSpace:screen];
    CGPoint across = [view convertPoint:CGPointMake(CGRectGetMaxX(own), CGRectGetMinY(own))
                       toCoordinateSpace:screen];
    CGPoint down = [view convertPoint:CGPointMake(CGRectGetMinX(own), CGRectGetMaxY(own))
                     toCoordinateSpace:screen];
    return CGAffineTransformMake((across.x - origin.x) / width,
                                 (across.y - origin.y) / width,
                                 (down.x - origin.x) / height,
                                 (down.y - origin.y) / height,
                                 origin.x, origin.y);
}

CGAffineTransform QLRDisplayToViewTransform(UIView *view, CGRect display) {
    if (view == nil || CGRectIsEmpty(display)) {
        return CGAffineTransformIdentity;
    }
    CGAffineTransform fromView = QLRViewToScreenTransform(view);
    // A map that does not keep lengths and areas is no picture of a screen.
    if (fabs(fromView.a * fromView.d - fromView.b * fromView.c - 1.0) > 0.01) {
        return CGAffineTransformIdentity;
    }
    return CGAffineTransformInvert(fromView);
}