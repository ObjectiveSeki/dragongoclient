#import <TargetConditionals.h>

#if defined(CONFIGURATION_Debug) && TARGET_OS_SIMULATOR
#define DGS_STORE_SCREENSHOTS 1

#import <Foundation/Foundation.h>

@class GameList, GameViewController;

typedef NS_ENUM(NSUInteger, DGSStoreScreenshotScene) {
    DGSStoreScreenshotSceneNone,
    DGSStoreScreenshotSceneGameList,
    DGSStoreScreenshotSceneBoard,
    DGSStoreScreenshotSceneMessage,
    DGSStoreScreenshotSceneNotification,
};

DGSStoreScreenshotScene DGSStoreScreenshotSceneForLaunch(void);
GameList *DGSStoreScreenshotGames(DGSStoreScreenshotScene scene);
void DGSStoreScreenshotGameDidAppear(GameViewController *controller);
void DGSStoreScreenshotPrepareNotifications(void);

#endif
