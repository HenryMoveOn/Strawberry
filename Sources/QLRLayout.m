// SPDX-License-Identifier: MIT
#import "QLRLayout.h"

static CGFloat QLRClamp(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(MAX(value, low), high);
}

QLRLayout QLRMakeLayout(CGSize bounds,
                        BOOL leftSide,
                        CGFloat anchorY,
                        NSInteger count,
                        CGFloat preferredIconSize,
                        CGFloat preferredGap) {
    QLRLayout layout;
    memset(&layout, 0, sizeof(layout));
    layout.center = CGPointMake(bounds.width / 2.0, bounds.height / 2.0);

    CGFloat size = MAX(24.0, preferredIconSize);
    CGFloat gap = MAX(2.0, preferredGap);
    NSInteger wanted = MIN(MAX(count, 0), QLRLayoutMaxItems);
    layout.iconSize = size;
    layout.count = wanted;

    if (wanted == 0 || bounds.width < 60.0 || bounds.height < 60.0) {
        return layout;
    }

    // The whole disc has to fit across the shorter side; both orientations use
    // the bounds the overlay is laid out in, never a screen size.
    CGFloat maxRadius = MIN(bounds.width, bounds.height) / 2.0 - 2.0;

    CGFloat outer = maxRadius;
    CGFloat ringRadii[QLRLayoutMaxRings];
    NSInteger ringCounts[QLRLayoutMaxRings];

    for (NSInteger attempt = 0; attempt < 24; attempt++) {
        memset(ringRadii, 0, sizeof(ringRadii));
        memset(ringCounts, 0, sizeof(ringCounts));

        CGFloat pitch = size + gap;
        CGFloat radius = size * 1.75;
        NSInteger remaining = wanted;
        NSInteger rings = 0;
        while (remaining > 0 && rings < QLRLayoutMaxRings) {
            NSInteger capacity = (NSInteger)floor((2.0 * M_PI * radius) / pitch);
            capacity = MAX(3, capacity);
            NSInteger take = MIN(remaining, capacity);
            ringRadii[rings] = radius;
            ringCounts[rings] = take;
            rings++;
            remaining -= take;
            radius += pitch;
        }

        outer = ringRadii[rings - 1] + size / 2.0;
        if (outer <= maxRadius) {
            layout.ringCount = rings;
            break;
        }
        // Shrink the icon and the pitch by the same factor and try again.
        CGFloat factor = maxRadius / outer;
        size *= factor;
        gap *= factor;
        layout.ringCount = rings;
        if (size < 22.0) {
            break;
        }
    }

    layout.iconSize = size;
    for (NSInteger ring = 0; ring < layout.ringCount; ring++) {
        layout.ringRadii[ring] = ringRadii[ring];
        layout.ringCounts[ring] = ringCounts[ring];
    }
    layout.maxRadius = MIN(outer, maxRadius);
    layout.centerRadius = MAX(20.0, size * 0.62);

    // Anchored to the edge the gesture came from: the disc's outermost point
    // touches it, in either orientation.
    CGFloat x = leftSide ? layout.maxRadius : bounds.width - layout.maxRadius;
    CGFloat low = layout.maxRadius + 2.0;
    CGFloat high = bounds.height - layout.maxRadius - 2.0;
    CGFloat y = (high < low) ? bounds.height / 2.0 : QLRClamp(anchorY, low, high);
    layout.center = CGPointMake(x, y);

    NSInteger slot = 0;
    for (NSInteger ring = 0; ring < layout.ringCount && slot < QLRLayoutMaxItems; ring++) {
        NSInteger slots = layout.ringCounts[ring];
        CGFloat radius = layout.ringRadii[ring];
        for (NSInteger index = 0; index < slots && slot < QLRLayoutMaxItems; index++) {
            CGFloat angle = -M_PI_2 + 2.0 * M_PI * (CGFloat)index / (CGFloat)slots;
            layout.angles[slot] = angle;
            layout.radii[slot] = radius;
            slot++;
        }
    }
    layout.count = slot;

    return layout;
}

CGPoint QLRLayoutItemPoint(QLRLayout layout, NSInteger index) {
    if (index < 0 || index >= layout.count || index >= QLRLayoutMaxItems) {
        return layout.center;
    }
    CGFloat radius = layout.radii[index];
    CGFloat angle = layout.angles[index];
    return CGPointMake(layout.center.x + cos(angle) * radius,
                       layout.center.y + sin(angle) * radius);
}
