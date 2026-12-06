//
// CurrentGamesController
//
// Controller driving the list of games which are ready for moves.
// If TEST_GAMES is set, the game list will also contain a bunch
// of SGFs at various points in the game, for testing the game views.
//

#import "DGSPhoneAppDelegate.h"
#import "CurrentGamesController.h"
#import "SpinnerView.h"
#import "GameViewController.h"
#import "InviteViewController.h"
#import "LoadingCell.h"
#import "DGSPushServer.h"
#import "Invite.h"
#import "DeveloperNoteViewController.h"
#import "../Screenshots/DGSStoreScreenshots.h"

#define kSectionGames       0
#define kSectionInvites     1

static NSString * const DGSDeveloperWelcomeSeenKey = @"DGSDeveloperWelcomeSeen";
static NSString * const DGSDeveloperMessageReadKey = @"DGSDeveloperMessageReadIdentifier";
static NSString * const DGSCurrentDeveloperMessageIdentifier = @"2026-revival";

@interface CurrentGamesController ()

@property(nonatomic, copy) GameList *games;
@property(nonatomic, copy) GameList *runningGames;
@property(nonatomic) NSInteger displayedGameSegment;
@property(nonatomic) BOOL loadingNewRunningGamesPage;
@property(nonatomic, strong) UIButton *developerNoteButton;
@property(nonatomic, strong) UIButton *developerAnnouncementButton;
@property(nonatomic, copy) NSArray<NSLayoutConstraint *> *developerNoteButtonConstraints;
@property(nonatomic, strong) NSLayoutConstraint *developerNoteButtonBottomConstraint;


@property (nonatomic, strong) SpinnerView *spinner;

// Keep track of the refresh operation, so we can make sure only one is running at a time
// (so we don't slam DGS)
@property (nonatomic, strong) NSOperation *refreshOperation;
@property (nonatomic) BOOL refreshInProgress;
@property (nonatomic) NSUInteger refreshGeneration;

@end

typedef NS_ENUM(NSUInteger, GameSection) {
    kGameSectionMyMove,
    kGameSectionRunningGames,
    kGameSectionCount
};

@implementation CurrentGamesController

#pragma mark - Pseudo-properties

#pragma mark -
#pragma mark View lifecycle

- (void)viewDidLoad {
	[super viewDidLoad];
    self.displayedGameSegment = self.gameListTypeControl.selectedSegmentIndex;
    // The subtitle and 38-point stone need breathing room beyond a 44-point row.
    self.tableView.rowHeight = 64;
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(forceRefreshGames) forControlEvents:UIControlEventValueChanged];
    self.spinner = [[SpinnerView alloc] initInView:self.view];
    // Keep the final game row clear of the persistent developer-message button.
    UIEdgeInsets contentInset = self.tableView.contentInset;
    contentInset.bottom += 52;
    self.tableView.contentInset = contentInset;
    UIEdgeInsets indicatorInsets = self.tableView.verticalScrollIndicatorInsets;
    indicatorInsets.bottom += 52;
    self.tableView.verticalScrollIndicatorInsets = indicatorInsets;
    
    self.noGamesView.translatesAutoresizingMaskIntoConstraints = YES;
    self.developerNoteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.developerNoteButton.accessibilityIdentifier = @"developerNoteButton";
    [self.developerNoteButton addTarget:self action:@selector(showDeveloperNote) forControlEvents:UIControlEventTouchUpInside];
    self.developerAnnouncementButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.developerAnnouncementButton.titleLabel.numberOfLines = 0;
    self.developerAnnouncementButton.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.developerAnnouncementButton.accessibilityIdentifier = @"developerAnnouncementButton";
    [self.developerAnnouncementButton addTarget:self action:@selector(showDeveloperNote) forControlEvents:UIControlEventTouchUpInside];
    [self updateDeveloperNoteControls];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIColor *accentColor = [UIColor systemOrangeColor];
    self.navigationController.navigationBar.tintColor = accentColor;
    self.logoutButton.tintColor = accentColor;
    self.addGameButton.tintColor = accentColor;
    self.gameListTypeControl.tintColor = accentColor;
    NSDictionary *segmentTitleAttributes = @{NSForegroundColorAttributeName: accentColor};
    [self.gameListTypeControl setTitleTextAttributes:segmentTitleAttributes forState:UIControlStateNormal];
    [self.gameListTypeControl setTitleTextAttributes:segmentTitleAttributes forState:UIControlStateSelected];
    [self.gameListTypeControl setTitleTextAttributes:segmentTitleAttributes forState:UIControlStateHighlighted];
    [self.gameListTypeControl setTitleTextAttributes:
        @{NSForegroundColorAttributeName: [accentColor colorWithAlphaComponent:0.35]}
        forState:UIControlStateDisabled];

    // A delayed logout animation must never survive the login controller.
    [self.spinner dismiss:NO];
    self.spinner.label.text = @"Loading…";
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
#if DGS_STORE_SCREENSHOTS
    DGSStoreScreenshotScene scene = DGSStoreScreenshotSceneForLaunch();
    if (scene != DGSStoreScreenshotSceneNone) {
        [self showScreenshotScene:scene];
        return;
    }
#endif
    NSLog(@"Showing current games view and refreshing games...");

	[self refreshGames];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(forceRefreshGames) name:ReceivedNewGamesNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshGames) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clearGameList) name:PlayerDidLogoutNotification object:nil];
}

#if DGS_STORE_SCREENSHOTS
- (void)showScreenshotScene:(DGSStoreScreenshotScene)scene {
    if (self.games) return;

    self.games = DGSStoreScreenshotGames(scene);
    self.runningGames = self.games;
    self.gameListTypeControl.selectedSegmentIndex = kGameSectionMyMove;
    self.tableView.allowsSelection = NO;
    self.refreshControl = nil;
    self.logoutButton.action = nil;
    self.addGameButton.action = nil;
    self.developerNoteButton.hidden = YES;
    self.tableView.tableFooterView = nil;
    [self.tableView reloadData];

    if (scene == DGSStoreScreenshotSceneBoard || scene == DGSStoreScreenshotSceneMessage) {
        [self performSegueWithIdentifier:@"ShowGame" sender:self.games.games.firstObject];
    }
}
#endif

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self.refreshOperation cancel];
    self.refreshOperation = nil;
    self.refreshInProgress = NO;
    self.refreshGeneration++;
    [self.refreshControl endRefreshing];
    [self.spinner dismiss:NO];
    [self setEnabled:YES];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setEnabled:(BOOL)enabled {
    self.logoutButton.enabled = enabled;
    self.addGameButton.enabled = enabled;
    self.tableView.userInteractionEnabled = enabled;
}

#pragma mark - UI Actions

- (void)didRefreshWithGames:(GameList *)currentGames
               runningGames:(GameList *)runningGames
                       error:(NSError *)error
                  generation:(NSUInteger)generation {
    // Requests from the previous login may finish after a new user signs in.
    if (generation != self.refreshGeneration) {
        return;
    }

    self.refreshOperation = nil;
    self.refreshInProgress = NO;
    [self setEnabled:YES];
    [self.refreshControl endRefreshing];
    
    if (!error) {
        [self handleGameListChanges:currentGames runningGameListChanges:runningGames];
    }
}

- (void)refreshGames {
    // Block refreshes if we're already in the process of refreshing
    if (self.refreshInProgress) {
        return;
    }

    self.refreshInProgress = YES;
    NSUInteger generation = ++self.refreshGeneration;
    [self setEnabled:NO];
    self.refreshOperation = [[GenericGameServer sharedGameServer] getCurrentGames:^(GameList *currentGames) {
        [[GenericGameServer sharedGameServer] getRunningGames:^(GameList *runningGames) {
            [self didRefreshWithGames:currentGames
                         runningGames:runningGames
                                error:nil
                           generation:generation];
        } onError:^(NSError *error) {
            [self didRefreshWithGames:nil
                         runningGames:nil
                                error:error
                           generation:generation];
        }];
    } onError:^(NSError *error) {
        [self didRefreshWithGames:nil
                     runningGames:nil
                            error:error
                       generation:generation];
    }];
}

- (void)forceRefreshGames {
    [self.refreshOperation cancel];
    self.refreshInProgress = YES;
    NSUInteger generation = ++self.refreshGeneration;
    [self setEnabled:NO];
    self.refreshOperation = [[GenericGameServer sharedGameServer] refreshCurrentGames:^(GameList *currentGames) {
        [[GenericGameServer sharedGameServer] refreshRunningGames:^(GameList *runningGames) {
            [self didRefreshWithGames:currentGames
                         runningGames:runningGames
                                error:nil
                           generation:generation];
        } onError:^(NSError *error) {
            [self didRefreshWithGames:nil
                         runningGames:nil
                                error:error
                           generation:generation];
        }];
    } onError:^(NSError *error) {
        [self didRefreshWithGames:nil
                     runningGames:nil
                            error:error
                       generation:generation];
    }];
}

- (void)getMoreRunningGames {
    [[GenericGameServer sharedGameServer] addGamesToGameList:self.runningGames onSuccess:^(GameList *runningGames) {
        [self handleGameListChanges:self.games runningGameListChanges:runningGames];
        self.loadingNewRunningGamesPage = NO;
    } onError:^(NSError *error) {
#warning TODO: maybe allow the new page link to be tapped in this state?
        self.loadingNewRunningGamesPage = NO;
    }];
}

- (IBAction)logout {
    UIAlertController *logoutAlert = [UIAlertController alertControllerWithTitle:@"Logout?"
                                                                         message:@"Are you sure you want to logout from the Dragon Go Server?"
                                                                  preferredStyle:UIAlertControllerStyleAlert];

    UIAlertAction *noLogoutAction = [UIAlertAction actionWithTitle:@"Don't logout"
                                                             style:UIAlertActionStyleCancel
                                                           handler:^(UIAlertAction * action) {
        // do nothing
    }];
    [logoutAlert addAction:noLogoutAction];

    UIAlertAction *logoutAction = [UIAlertAction actionWithTitle:@"Logout"
                                                           style:UIAlertActionStyleDestructive
                                                         handler:^(UIAlertAction * action) {
        [self setEnabled:NO];
        self.spinner.label.text = @"Logging out…";
        [self.spinner show];
        [[GenericGameServer sharedGameServer] logout:^(NSError *error) {
            [self setEnabled:YES];
            [self.spinner dismiss:YES];
        }];
    }];
    [logoutAlert addAction:logoutAction];
    
    [self presentViewController:logoutAlert animated:YES completion:nil];
}

- (IBAction)gameListTypeChanged:(id)sender {
    self.displayedGameSegment = self.gameListTypeControl.selectedSegmentIndex;
    [self.tableView reloadData];
    if ([self.games count] == 0 && self.displayedGameSegment == kGameSectionMyMove) {
        [self showNoGamesView:YES];
    } else {
        [self showNoGamesView:NO];
    }
}

#pragma mark - Helper Actions

- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
    if ([segue.identifier isEqualToString:@"ShowGame"]) {
        GameViewController *controller = segue.destinationViewController;
        Game *game = (Game *)sender;
        controller.game = game;
        controller.readOnly = !game.myTurn;
    } else if ([segue.identifier isEqualToString:@"ShowInvite"]) {
        InviteViewController *controller = segue.destinationViewController;
        Invite *invite = (Invite *)sender;
        controller.invite = invite;
    }
}

- (void)showNoGamesView:(bool)shouldShow {
    // Use normal table content so the empty state cannot cover the footer link.
    self.noGamesView.frame = CGRectMake(0, 0, CGRectGetWidth(self.tableView.bounds), 110);
    self.tableView.tableHeaderView = shouldShow ? self.noGamesView : nil;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.developerNoteButtonBottomConstraint.constant = -(self.tableView.safeAreaInsets.bottom + 8);

    if ([[NSUserDefaults standardUserDefaults] boolForKey:DGSDeveloperWelcomeSeenKey]) {
        return;
    }

    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    CGFloat height = MAX(60, [self.developerAnnouncementButton sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    if (CGRectGetWidth(self.developerAnnouncementButton.frame) != width || CGRectGetHeight(self.developerAnnouncementButton.frame) != height) {
        self.developerAnnouncementButton.frame = CGRectMake(0, 0, width, height);
        self.tableView.tableFooterView = self.developerAnnouncementButton;
    }
}

- (void)updateDeveloperNoteControls {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL hasSeenWelcome = [defaults boolForKey:DGSDeveloperWelcomeSeenKey];
    BOOL hasUnreadMessage = ![[defaults stringForKey:DGSDeveloperMessageReadKey]
        isEqualToString:DGSCurrentDeveloperMessageIdentifier];

    if (self.tableView.tableFooterView == self.developerAnnouncementButton) {
        self.tableView.tableFooterView = nil;
    }
    [self.developerAnnouncementButton removeFromSuperview];

    UIImage *icon = [UIImage systemImageNamed:hasUnreadMessage ? @"message.badge" : @"message"];
    if (!icon) {
        icon = [UIImage systemImageNamed:@"message"];
    }
    UIButtonConfiguration *iconConfiguration = [UIButtonConfiguration plainButtonConfiguration];
    iconConfiguration.image = icon;
    iconConfiguration.preferredSymbolConfigurationForImage =
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular];
    iconConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(10, 10, 10, 10);
    self.developerNoteButton.configuration = iconConfiguration;
    self.developerNoteButton.accessibilityLabel = hasUnreadMessage
        ? @"Unread note from the developer"
        : @"Note from the developer";

    if (!self.developerNoteButton.superview) {
        [self.tableView addSubview:self.developerNoteButton];
        self.developerNoteButton.translatesAutoresizingMaskIntoConstraints = NO;
        self.developerNoteButtonBottomConstraint =
            [self.developerNoteButton.bottomAnchor constraintEqualToAnchor:self.tableView.frameLayoutGuide.bottomAnchor constant:-8];
        self.developerNoteButtonConstraints = @[
            [self.developerNoteButton.widthAnchor constraintEqualToConstant:44],
            [self.developerNoteButton.heightAnchor constraintEqualToConstant:44],
            [self.developerNoteButton.trailingAnchor constraintEqualToAnchor:self.tableView.frameLayoutGuide.trailingAnchor constant:-10],
            self.developerNoteButtonBottomConstraint
        ];
        [NSLayoutConstraint activateConstraints:self.developerNoteButtonConstraints];
    }

    if (!hasSeenWelcome) {
        NSMutableParagraphStyle *paragraphStyle = [[NSMutableParagraphStyle alloc] init];
        paragraphStyle.alignment = NSTextAlignmentCenter;
        paragraphStyle.paragraphSpacing = 3;
        UIFont *titleFont = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleHeadline]
            scaledFontForFont:[UIFont boldSystemFontOfSize:17]];
        UIFont *detailFont = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        NSMutableAttributedString *title = [[NSMutableAttributedString alloc]
            initWithString:@"Notifications are back!\n"
                attributes:@{NSFontAttributeName: titleFont,
                             NSParagraphStyleAttributeName: paragraphStyle}];
        [title appendAttributedString:[[NSAttributedString alloc]
            initWithString:@"Read a note from the developer ›"
                attributes:@{NSFontAttributeName: detailFont,
                             NSParagraphStyleAttributeName: paragraphStyle}]];
        UIButtonConfiguration *announcementConfiguration = [UIButtonConfiguration plainButtonConfiguration];
        announcementConfiguration.attributedTitle = title;
        announcementConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(16, 24, 16, 24);
        self.developerAnnouncementButton.configuration = announcementConfiguration;
        self.developerAnnouncementButton.translatesAutoresizingMaskIntoConstraints = YES;
        self.tableView.tableFooterView = self.developerAnnouncementButton;
    }
}

- (void)showDeveloperNote {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:DGSDeveloperWelcomeSeenKey];
    [defaults setObject:DGSCurrentDeveloperMessageIdentifier forKey:DGSDeveloperMessageReadKey];
    [self updateDeveloperNoteControls];

    DeveloperNoteViewController *note = [[DeveloperNoteViewController alloc] init];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:note];
    navigation.navigationBar.prefersLargeTitles = NO;
    navigation.view.tintColor = self.view.tintColor;
    navigation.view.backgroundColor = [UIColor colorNamed:@"AppBackground"];
    [self presentViewController:navigation animated:YES completion:nil];
}

#pragma mark - Game list management

- (void)clearGameList {
    [self.refreshOperation cancel];
    self.refreshOperation = nil;
    self.refreshInProgress = NO;
    self.refreshGeneration++;
    [self.refreshControl endRefreshing];
    [self.spinner dismiss:NO];
    [self setEnabled:YES];
    [self handleGameListChanges:nil runningGameListChanges:nil];
}

- (GameList *)gameListByAppendingTestGamesTo:(GameList *)gameList {
    NSArray *testGames = @[@"AlphaGo", @"Start Handicap Game", @"Handicap Stones Placed", @"First Score", @"Multiple Scoring Passes", @"Pass Should Be Move 200", @"Game with Message", @"25x25 Handicap Stones"];
    NSMutableOrderedSet *mutableGames = [[NSMutableOrderedSet alloc] initWithCapacity:[testGames count]];
    for (int i = 0; i < [testGames count]; i++) {
        Game *game = [[Game alloc] init];
        NSString *name = testGames[i];
        game.opponent = name;
        game.sgfString = [NSString stringWithContentsOfFile:[[NSBundle mainBundle] pathForResource:name ofType:@"sgf"] encoding:NSUTF8StringEncoding error:NULL];
        game.color = kMovePlayerBlack;
        game.time = @"Test";
        game.gameId = 100000000 + i;
        game.moveId = 100;
        game.myTurn = YES;
        
        [mutableGames addObject:game];
    }
    
    MutableGameList *mutableGameList = [gameList mutableCopy];
    
    [mutableGameList addGames:mutableGames];
    return mutableGameList;
}

- (void)handleGameListChanges:(GameList *)gameList
       runningGameListChanges:(GameList *)runningGameList {
    
#if TEST_GAMES
    gameList = [self gameListByAppendingTestGamesTo:gameList];
#endif
    
    if (gameList && ![self.games isEqual:gameList]) {
        NSLog(@"Game list changed!");
        [[DGSPushServer sharedPushServer] updateGameList:gameList completionHandler:^{ } errorHandler:^(NSError *error) { }];
        ((DGSPhoneAppDelegate *)[[UIApplication sharedApplication] delegate]).lastKnownMove = [gameList.games valueForKeyPath:@"@max.lastMove"];
    }
    
    self.games = gameList;
    self.runningGames = runningGameList;
    [self.tableView reloadData];
    
#ifdef INVITES_ENABLED
    [[UIApplication sharedApplication] setApplicationIconBadgeNumber:[self.games count] + [self.games inviteCount]];
#else
    [[UIApplication sharedApplication] setApplicationIconBadgeNumber:[self.games count]];
#endif
    if ([self.games count] == 0 && self.displayedGameSegment == kGameSectionMyMove) {
        [self showNoGamesView:YES];
    } else {
        [self showNoGamesView:NO];
    }
}

#pragma mark - Table view data source

- (GameList *)selectedGameList {
    if (self.displayedGameSegment == kGameSectionMyMove) {
        return self.games;
    } else if (self.displayedGameSegment == kGameSectionRunningGames) {
        return self.runningGames;
    }
    return nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
#ifdef INVITES_ENABLED
    if (self.displayedGameSegment == kGameSectionMyMove) {
        return 2;
    } else {
        return 1;
    }
#else
    return 1;
#endif
}

- (BOOL)showsLoadingRow {
    return self.displayedGameSegment == kGameSectionRunningGames && self.runningGames.hasMorePages;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    GameList *selectedGameList = [self selectedGameList];

    if (section == 0) {
        NSInteger count = [selectedGameList count];
        if ([self showsLoadingRow]) {
            count += 1; // for the activity indicator
        }
        return count;
    } else {
        //invites
        return [selectedGameList inviteCount];
    }
}

- (Game *)gameForRowAtIndexPath:(NSIndexPath *)indexPath {
    GameList *selectedGameList = [self selectedGameList];
    if (indexPath.row < [selectedGameList.games count]) {
        return [selectedGameList.games objectAtIndex:indexPath.row];
    } else {
        return nil;
    }
}

- (Invite *)inviteForRowAtIndexPath:(NSIndexPath *)indexPath {
    GameList *selectedGameList = [self selectedGameList];
    return indexPath.row < selectedGameList.inviteCount ? selectedGameList.invites[indexPath.row] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForGame:(Game *)game {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"GameCell"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    
    if ([game color] == kMovePlayerBlack) {
        [cell.imageView setImage:[UIImage imageNamed:@"Black"]];
    } else {
        [cell.imageView setImage:[UIImage imageNamed:@"White"]];
    }
    cell.textLabel.text = game.opponent;
    cell.detailTextLabel.text = game.time;
    
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForInvite:(Invite *)invite {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"GameCell"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    
    cell.textLabel.text = invite.opponent;
    cell.detailTextLabel.text = @"Invite";
    return cell;
}

- (UITableViewCell *)loadingCellForTableView:(UITableView *)tableView {
    LoadingCell *loadingCell = [tableView dequeueReusableCellWithIdentifier:@"LoadingCell"];
    [loadingCell.activityIndicator startAnimating];
    return loadingCell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kSectionGames) {
        Game *game = [self gameForRowAtIndexPath:indexPath];
        if (game) {
            return [self tableView:tableView cellForGame:game];
        }
        if ([self showsLoadingRow] && indexPath.row == self.runningGames.count) {
            UITableViewCell *cell = [self loadingCellForTableView:tableView];
            if (!self.loadingNewRunningGamesPage) {
                self.loadingNewRunningGamesPage = YES;
                [self getMoreRunningGames];
            }
            return cell;
        }
    } else {
        Invite *invite = [self inviteForRowAtIndexPath:indexPath];
        if (invite) {
            return [self tableView:tableView cellForInvite:invite];
        }
    }

    // A layout pass during refresh can still request a row from the previous list.
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.hidden = YES;
    cell.userInteractionEnabled = NO;
    return cell;
}

#pragma mark -
#pragma mark Table view delegate

- (void)tableView:(UITableView *)theTableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [theTableView cellForRowAtIndexPath:indexPath];

    if (indexPath.section == kSectionGames) {
        Game *game = [self gameForRowAtIndexPath:indexPath];
        if (!game) {
            return;
        }
        [self setEnabled:NO];
        UIActivityIndicatorView *activityView =
        [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        [activityView startAnimating];
        [cell setAccessoryView:activityView];
        
        [[GenericGameServer sharedGameServer] getSgfForGame:game onSuccess:^(Game *game) {
            [cell setAccessoryView:nil];
            [self setEnabled:YES];
            [self performSegueWithIdentifier:@"ShowGame" sender:game];
        } onError:^(NSError *error) {
            [cell setAccessoryView:nil];
            [self setEnabled:YES];
        }];
    } else if (indexPath.section == kSectionInvites) {
        Invite *selectedInvite = [self inviteForRowAtIndexPath:indexPath];
        if (!selectedInvite) {
            return;
        }
        [self setEnabled:NO];
        [[GenericGameServer sharedGameServer] getInviteDetails:selectedInvite onSuccess:^(Invite *invite) {
            [cell setAccessoryView:nil];
            [self setEnabled:YES];
            [self performSegueWithIdentifier:@"ShowInvite" sender:invite];
        } onError:^(NSError *error) {
            [cell setAccessoryView:nil];
            [self setEnabled:YES];
        }];


    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
#ifdef INVITES_ENABLED
    if (section == 0) {
        return @"Games";
    } else {
        return @"Invitations";
    }
#else
    return nil;
#endif
}

#pragma mark -
#pragma mark Memory management

- (void)didReceiveMemoryWarning {
    // Releases the view if it doesn't have a superview.
    [super didReceiveMemoryWarning];

    // Relinquish ownership any cached data, images, etc that aren't in use.
}

@end
