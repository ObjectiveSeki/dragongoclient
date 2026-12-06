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

static void ExportBoardArtwork(GoBoardView *boardView) {
    CGSize canvas = CGSizeMake(5244, 2950);
    CGRect bounds = boardView.bounds;
    if (CGRectIsEmpty(bounds)) return;
    CGFloat scale = canvas.width / CGRectGetWidth(bounds);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvas format:format];
    UIImage *artwork = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextTranslateCTM(context.CGContext, 0, canvas.height / 2 - CGRectGetMidY(bounds) * scale);
        CGContextScaleCTM(context.CGContext, scale, scale);
        [boardView.layer renderInContext:context.CGContext];
    }];
    NSURL *documents = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                               inDomains:NSUserDomainMask] firstObject];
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
