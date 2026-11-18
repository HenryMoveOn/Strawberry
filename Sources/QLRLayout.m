// SPDX-License-Identifier: MIT
#import "QLRLayout.h"

QLRLayout QLRMakeLayout(CGSize bounds,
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
    // The middle of the menu is a target of its own and it is twice the reach it
    // used to be. Both it and the first ring follow the icon size, so both are
    // worked out again on every shrink attempt.
    CGFloat centerRadius = MAX(40.0, size * 0.62 * 2.0);
    layout.centerRadius = centerRadius;

    for (NSInteger attempt = 0; attempt < 24; attempt++) {
        memset(ringRadii, 0, sizeof(ringRadii));
        memset(ringCounts, 0, sizeof(ringCounts));

        centerRadius = MAX(40.0, size * 0.62 * 2.0);
        CGFloat pitch = size + gap;
        // The first ring starts outside the centre button, never under it.
        CGFloat radius = MAX(size * 1.75, centerRadius + size * 0.5 + gap * 1.5);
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
    layout.centerRadius = centerRadius;
    for (NSInteger ring = 0; ring < layout.ringCount; ring++) {
        layout.ringRadii[ring] = ringRadii[ring];
        layout.ringCounts[ring] = ringCounts[ring];
    }
    layout.maxRadius = MIN(outer, maxRadius);

    // The middle of the overlay, which is the middle of the screen in both
    // orientations. `layout.center` was set to it at the top and is never moved
    // again: nothing here reads a screen size or a safe-area inset.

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
