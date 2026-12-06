#import "DGSStoreScreenshots.h"

#if DGS_STORE_SCREENSHOTS

#import <UserNotifications/UserNotifications.h>

#import "Game.h"
#import "GameList.h"
#import "GameViewController.h"
#import "GoBoardView.h"
#import "MessageView.h"

static NSString *ScreenshotSGF(void) {
    return NSProcessInfo.processInfo.environment[@"DGS_SCREENSHOT_SGF"];
}

DGSStoreScreenshotScene DGSStoreScreenshotSceneForLaunch(void) {
    NSString *scene = NSProcessInfo.processInfo.environment[@"DGS_SCREENSHOT_SCENE"];
    if ([scene isEqualToString:@"list"]) return DGSStoreScreenshotSceneGameList;
    if ([scene isEqualToString:@"notification"]) return DGSStoreScreenshotSceneNotification;
    if (ScreenshotSGF().length > 0) {
        if ([scene isEqualToString:@"board"]) return DGSStoreScreenshotSceneBoard;
        if ([scene isEqualToString:@"message"]) return DGSStoreScreenshotSceneMessage;
    }
    return DGSStoreScreenshotSceneNone;
}

GameList *DGSStoreScreenshotGames(DGSStoreScreenshotScene scene) {
    BOOL showGame = scene == DGSStoreScreenshotSceneBoard || scene == DGSStoreScreenshotSceneMessage;
    NSArray<NSString *> *names = showGame ? @[@"Gennan Inseki"]
        : @[@"Aki Tanaka", @"Maya Lewis", @"Jun Park", @"Alex Chen", @"Sam Rivera"];
    NSArray<NSString *> *times = @[@"F: 29d 4h (+ 1d)", @"J: 5d 2h (5 × 24h)", @"F: 12d 8h (+ 1d)", @"C: 3d 6h", @"F: 17d 2h (+ 2d)"];
    NSMutableOrderedSet<Game *> *games = [NSMutableOrderedSet orderedSet];
    for (NSUInteger index = 0; index < names.count; index++) {
        Game *game = [[Game alloc] init];
        game.gameId = -(int)(index + 1);
        game.opponent = names[index];
        game.time = times[index];
        game.color = index % 2 ? kMovePlayerWhite : kMovePlayerBlack;
        [games addObject:game];
    }
    if (showGame) games.firstObject.sgfString = ScreenshotSGF();
    return [[GameList alloc] initWithGames:games invites:nil pathFormat:nil hasMorePages:NO offset:0];
}

static void DrawGoBowl(UIImage *image, CGPoint center, CGFloat diameter, CGFloat visibleWidth, CGFloat splitY, BOOL lidFirst) {
    CGImageRef source = image.CGImage;

    // Each asset contains an upright bowl above its lid. Slice at the seam so
    // we can swap their positions without rotating the stones or the lighting.
    CGFloat imageWidth = CGImageGetWidth(source);
    CGFloat imageHeight = CGImageGetHeight(source);
    CGFloat scale = diameter / visibleWidth;
    CGFloat width = imageWidth * scale;
    CGFloat gap = diameter * 0.08;
    CGFloat y = center.y - (imageHeight * scale + gap) / 2;
    CGRect bowl = CGRectMake(0, 0, imageWidth, splitY);
    CGRect lid = CGRectMake(0, splitY, imageWidth, imageHeight - splitY);
    CGRect parts[] = {lidFirst ? lid : bowl, lidFirst ? bowl : lid};
    for (NSUInteger i = 0; i < 2; i++) {
        CGImageRef part = CGImageCreateWithImageInRect(source, parts[i]);
        CGFloat height = CGRectGetHeight(parts[i]) * scale;
        if (part) {
            [[UIImage imageWithCGImage:part] drawInRect:CGRectMake(center.x - width / 2, y, width, height)];
            CGImageRelease(part);
        }
        y += height + gap;
    }
}

static void ExportBoardArtwork(GoBoardView *boardView) {
    CGSize canvas = CGSizeMake(5244, 2950);
    CGRect bounds = boardView.bounds;
    if (CGRectIsEmpty(bounds)) return;
    NSURL *documents = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                               inDomains:NSUserDomainMask] firstObject];
    NSURL *assets = [documents URLByAppendingPathComponent:@"store-screenshot-assets" isDirectory:YES];
    UIImage *blackBowl = [UIImage imageWithContentsOfFile:[assets URLByAppendingPathComponent:@"BlackBowl.png"].path];
    UIImage *whiteBowl = [UIImage imageWithContentsOfFile:[assets URLByAppendingPathComponent:@"WhiteBowl.png"].path];
    if (!blackBowl.CGImage || !whiteBowl.CGImage) {
        NSLog(@"Missing bowl artwork in %@. Run the screenshot capture script to install it.", assets.path);
        return;
    }
    CGFloat scale = MIN(canvas.width / CGRectGetWidth(bounds), canvas.height / CGRectGetHeight(bounds)) * 0.94;
    CGFloat sideMargin = (canvas.width - CGRectGetWidth(bounds) * scale) / 2;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas format:format];
    UIImage *artwork = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextSetRGBFillColor(context.CGContext, 0.13, 0.15, 0.14, 1);
        CGContextFillRect(context.CGContext, (CGRect){CGPointZero, canvas});
        // Match the player bar: Black on the left, White on the right.
        CGFloat boardWidth = CGRectGetWidth(bounds) * scale;
        CGFloat diameter = boardWidth / 3;
        CGFloat leftX = sideMargin - diameter / 2 - boardWidth * 0.02;
        CGFloat blackY = canvas.height * 0.37;
        // Widths and seam positions are in the source PNG's pixels, excluding transparent padding.
        DrawGoBowl(blackBowl, CGPointMake(leftX, blackY), diameter, 660, 667, NO);
        DrawGoBowl(whiteBowl, CGPointMake(canvas.width - leftX, canvas.height - blackY),
                   diameter, 634, 685, YES);
        CGContextTranslateCTM(context.CGContext, canvas.width / 2 - CGRectGetMidX(bounds) * scale,
                              canvas.height / 2 - CGRectGetMidY(bounds) * scale);
        CGContextScaleCTM(context.CGContext, scale, scale);
        [boardView.layer renderInContext:context.CGContext];
    }];
    [UIImagePNGRepresentation(artwork) writeToURL:[documents URLByAppendingPathComponent:@"Go Board Artwork.png"] atomically:YES];
}

void DGSStoreScreenshotGameDidAppear(GameViewController *controller) {
    DGSStoreScreenshotScene scene = DGSStoreScreenshotSceneForLaunch();
    if (scene == DGSStoreScreenshotSceneMessage && !controller.messageView.superview) {
        [controller showMessageWindow];
    }
    if (scene == DGSStoreScreenshotSceneBoard &&
        [NSProcessInfo.processInfo.environment[@"DGS_SCREENSHOT_EXPORT_ARTWORK"] isEqualToString:@"1"]) {
        // Let the board draw its stones before rendering its layer for the store art.
        dispatch_async(dispatch_get_main_queue(), ^{
            ExportBoardArtwork(controller.boardView);
        });
    }
}

void DGSStoreScreenshotPrepareNotifications(void) {
    if (DGSStoreScreenshotSceneForLaunch() == DGSStoreScreenshotSceneNotification) {
        [[UNUserNotificationCenter currentNotificationCenter]
            requestAuthorizationWithOptions:UNAuthorizationOptionAlert
                          completionHandler:^(BOOL granted, NSError *error) {}];
    }
}

#endif
