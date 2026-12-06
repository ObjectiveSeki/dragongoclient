//
//  GameViewController.mm
//  DGSPhone
//
//  Created by Justin Weiss on 6/5/10.
//  Copyright 2010 Justin Weiss. All rights reserved.
//

#import "GameViewController.h"
#import "FuegoBoard.h"
#import "Game.h"
#import "GoBoardView.h"
#import "MessageView.h"
#import "SpinnerView.h"
#import "NSTimer+Blocks.h"
#import "DGSPushServer.h"
#import "../Screenshots/DGSStoreScreenshots.h"

@interface GameViewController ()

@property(nonatomic, strong) FuegoBoard *board;
@property(nonatomic) BoardState boardState;

@property (nonatomic, weak) IBOutlet NSLayoutConstraint *scrollViewTopConstraint;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *scrollViewBottomConstraint;

// Zooming state
@property (nonatomic, assign) CGFloat currentZoomScale;
@property (nonatomic, assign) CGFloat maximumZoomScale;
@property (nonatomic, assign) CGFloat minimumZoomScale;

// SGF Sharing
@property (nonatomic, strong) UIDocumentInteractionController *shareController;
@property (nonatomic, strong) NSOperationQueue *sgfShareQueue;
@property (nonatomic, strong) NSOperation *sgfShareOperation;

@property (nonatomic, strong) SpinnerView *spinner;

// A timer that's triggered when the forward button is hit. It temporarily
// disables the resign button, to help avoid accidental keypresses.
@property (nonatomic, strong) NSTimer *resignInteractionTimer;

@property (nonatomic, strong) UIGestureRecognizer *goToBeginningGestureRecognizer;
@property (nonatomic, strong) UIGestureRecognizer *goToCurrentMoveGestureRecognizer;
@property (nonatomic, strong) UIGestureRecognizer *tappedBoardGestureRecognizer;

@end

const NSTimeInterval kDefaultResignTimerLength = 1.0;

@implementation GameViewController

#pragma mark - View lifecycle

// Implement viewDidLoad to do additional setup after loading the view, typically from a nib.
- (void)viewDidLoad {
    [super viewDidLoad];
    NSLog(@"ViewDidLoad");
    
	self.currentZoomScale = 1.0;
	self.navigationItem.title = [NSString stringWithFormat:@"vs. %@", [self.game opponent]];
    self.spinner = [[SpinnerView alloc] initInView:self.view];
    self.goToBeginningGestureRecognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(goToBeginning:)];
    self.goToCurrentMoveGestureRecognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(goToCurrentMove:)];
    
    self.tappedBoardGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleGoBoardTouch:)];
    [self.boardView addGestureRecognizer:self.tappedBoardGestureRecognizer];
    self.boardView.delegate = self;
    UIStackView *controls = (UIStackView *)self.toolbar.superview;
    controls.layoutMarginsRelativeArrangement = YES;
    controls.layoutMargins = UIEdgeInsetsMake(0, 0, 8, 0);

    if (self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        // The compact toolbar can draw its buttons outside its intrinsic height.
        [self.toolbar.heightAnchor constraintGreaterThanOrEqualToConstant:44.0].active = YES;
    }
    
    // make the toolbar translucent
    [self.toolbar setBackgroundImage:[UIImage new]
                  forToolbarPosition:UIBarPositionAny
                          barMetrics:UIBarMetricsDefault];
    [self.toolbar setShadowImage:[UIImage new]
              forToolbarPosition:UIBarPositionAny];
    
    UIView *divider = [[UIView alloc] init];
    divider.translatesAutoresizingMaskIntoConstraints = NO;
    divider.userInteractionEnabled = NO;
    divider.backgroundColor = [UIColor colorWithWhite:0.65f alpha:1.0f];
    [self.view insertSubview:divider aboveSubview:self.bottomBar];
    [NSLayoutConstraint activateConstraints:@[
        [divider.leadingAnchor constraintEqualToAnchor:self.bottomBar.leadingAnchor],
        [divider.trailingAnchor constraintEqualToAnchor:self.bottomBar.trailingAnchor],
        [divider.bottomAnchor constraintEqualToAnchor:self.bottomBar.topAnchor],
        [divider.heightAnchor constraintEqualToConstant:0.33f],
    ]];
    
    NSLog(@"creating board...");
    NSLog(@"BoardView: %@", self.boardView);
    // Make sure the board view doesn't go away. This should never happen!
    NSAssert(self.boardView, @"The board view went away.");
    
    FuegoBoard *theBoard = [[FuegoBoard alloc] initWithSGFString:[self.game sgfString]];
    self.boardView.board = theBoard;
    self.board = theBoard;

    if (self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        // The status bar's bottom edge moves to the safe-area top when hidden.
        [NSLayoutConstraint deactivateConstraints:@[self.scrollViewTopConstraint, self.scrollViewBottomConstraint]];
        [NSLayoutConstraint activateConstraints:@[
            [self.scrollView.topAnchor constraintEqualToAnchor:self.statusBar.bottomAnchor],
            [self.scrollView.bottomAnchor constraintEqualToAnchor:self.bottomBar.topAnchor],
            // At the overview scale (0.5), the square board must fit the viewport height.
            [self.boardView.widthAnchor constraintLessThanOrEqualToAnchor:self.scrollView.frameLayoutGuide.heightAnchor multiplier:2.0],
        ]];
        self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    }
    
    self.boardState = kBoardStateZoomedOut;
    self.currentZoomScale = [self zoomInScale];
    [self lockZoom];
    [self zoomToScale:0.5 center:self.boardView.center animated:NO];
    [self updateUI];
    
    [self handleLargeBoards:theBoard];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
    
    self.sgfShareQueue = [[NSOperationQueue alloc] init];
    self.sgfShareQueue.name = @"SGF saving queue";
}

#if DGS_STORE_SCREENSHOTS
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    DGSStoreScreenshotGameDidAppear(self);
}
#endif

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // On iPhone the bottom bar overlays the scroll view, which adds the safe-area inset itself.
    if (self.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        UIEdgeInsets insets = self.scrollView.contentInset;
        insets.bottom = MAX(0, CGRectGetHeight(self.bottomBar.bounds) - self.view.safeAreaInsets.bottom);
        if (!UIEdgeInsetsEqualToEdgeInsets(insets, self.scrollView.contentInset)) {
            self.scrollView.contentInset = insets;
        }
    }
    [self updateBoardPositionAnimated:NO];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
    [self.sgfShareQueue cancelAllOperations];
    self.sgfShareQueue = nil;
}

- (void)handleLargeBoards:(FuegoBoard *)theBoard {
    if ([theBoard size] > [FuegoBoard maximumSupportedBoardSize]) {
        UIAlertController *tooLargeAlert =
        [UIAlertController alertControllerWithTitle:nil
                                            message:S(@"Games larger than %dx%d can't be played in this app. Would you like to open this game in a browser instead?", [FuegoBoard maximumSupportedBoardSize], [FuegoBoard maximumSupportedBoardSize])
                                     preferredStyle:UIAlertControllerStyleAlert];
        
        UIAlertAction *noOpenAction =
        [UIAlertAction actionWithTitle:@"Don't Open"
                                 style:UIAlertActionStyleCancel
                               handler:^(UIAlertAction * action) {
                                   [self.navigationController popViewControllerAnimated:YES];
                               }];
        [tooLargeAlert addAction:noOpenAction];
        
        UIAlertAction *openAction =
        [UIAlertAction actionWithTitle:@"Open"
                                 style:UIAlertActionStyleDefault
                               handler:^(UIAlertAction * action) {
                                   [[GenericGameServer sharedGameServer] openGameInBrowser:self.game];
                                   [self.navigationController popViewControllerAnimated:YES];
                               }];
        [tooLargeAlert addAction:openAction];
        
        [self presentViewController:tooLargeAlert animated:YES completion:nil];
    }
}
#pragma mark - GameViewDelegate methods

- (void)showStatusMessage:(NSString *)statusMessage {
    self.statusLabel.text = statusMessage;
    if (statusMessage && statusMessage.length > 0) {
       if (self.statusPositionConstraint.constant <= 0) {
            self.statusBar.hidden = NO;
            [UIView animateWithDuration:0.3 animations:^{
                self.statusPositionConstraint.constant = self.statusBar.bounds.size.height;
                [self.view layoutIfNeeded];
            }];
        }
    } else {
        if (self.statusPositionConstraint.constant > 0) {
            [UIView animateWithDuration:0.3 animations:^{
                self.statusPositionConstraint.constant = 0;
                [self.view layoutIfNeeded];
            } completion:^(BOOL finished) {
                if (finished) {
                    self.statusBar.hidden = YES;
                }
            }];
        }
    }
}

#pragma mark - UI State

- (void)updateMessageState {
    BOOL hasCommentOrReply = [self.messageView hasMessageOrReply];
    BOOL canLeaveComment = !(self.readOnly || [self.board beforeCurrentMove]);
    
    [self setMessageIconState:hasCommentOrReply];
    self.messageView.showInputView = canLeaveComment;
    self.messageButton.enabled = (canLeaveComment || hasCommentOrReply);
}

- (void)replaceToolbarItemAtIndex:(int)itemIndex withItem:(UIBarButtonItem *)toolbarItem {
    int index = itemIndex * 2; // each item has something in between.
    if (toolbarItem == [self.toolbar.items objectAtIndex:index]) {
        return;
    }

    NSMutableArray *toolbarItems = [self.toolbar.items mutableCopy];
    [toolbarItems replaceObjectAtIndex:index withObject:toolbarItem];
    [self.toolbar setItems:toolbarItems animated:YES];
}

- (void)updateNavigationBar {
    if ([self.board canUndo]) {
		[self.navigationItem setRightBarButtonItem:[self undoButton] animated:YES];
	} else if (self.boardState == kBoardStateZoomedIn) {
        [self.navigationItem setRightBarButtonItem:self.zoomOutButton animated:YES];
    } else {
		[self.navigationItem setRightBarButtonItem:nil animated:YES];
	}
}

- (void)updateToolbar {
    if (self.readOnly) {
        self.resignButton.enabled = NO;
    } else {
        self.confirmButton.enabled = self.board.canSubmit;
        self.resignButton.enabled = self.board.canPassOrResign;
    }
    
    self.previousMoveButton.enabled = self.board.hasPreviousMove;
    self.nextMoveButton.enabled = self.board.beforeCurrentMove;
    
    if (self.board.beforeCurrentMove || [self.resignInteractionTimer isValid]) {
        [self replaceToolbarItemAtIndex:1 withItem:self.nextMoveButton];
    } else {
        [self replaceToolbarItemAtIndex:1 withItem:self.resignButton];
    }
 
    // ugh. This hack will probably break at some point. Hopefully I remember
    // that I wrote this when it does!
    [[self.nextMoveButton valueForKey:@"view"] addGestureRecognizer:self.goToCurrentMoveGestureRecognizer];
    [[self.previousMoveButton valueForKey:@"view"] addGestureRecognizer:self.goToBeginningGestureRecognizer];
}

- (void)updateUI {
    NSLog(@"BoardView: %@", self.boardView);
    // Make sure the board view doesn't go away. This should never happen!
    NSAssert(self.boardView, @"The board view went away.");
    self.messageView.message = self.board.comment;
    [self updateMessageState];
    [self updateNavigationBar];
    [self updateToolbar];
    [self.boardView setNeedsDisplay]; // show just placed move
}

// Sets the 'message waiting' toolbar indicator based on the value of hasMessage.
- (void)setMessageIconState:(BOOL)hasMessage {
	if (hasMessage) {
		self.messageButton.image = [UIImage imageNamed:@"Message Open"];
	} else {
		self.messageButton.image = [UIImage imageNamed:@"Message"];
	}
}

#pragma mark - Zooming and scrolling

// Is this board too small to justify zooming?
- (BOOL)isSmallBoard {
	return [self.board size] < 13;
}

- (float)zoomInScale {
	return (float)[self.board size] / 19.0;
}

- (CGRect)zoomRectForScrollView:(UIScrollView *)theScrollView withScale:(float)scale withCenter:(CGPoint)center {

    CGRect zoomRect;

    // The zoom rect is in the content view's coordinates.
    // At a zoom scale of 1.0, it would be the size of the
    // imageScrollView's bounds.
    // As the zoom scale decreases, so more content is visible,
    // the size of the rect grows.
    zoomRect.size.height = theScrollView.frame.size.height / scale;
    zoomRect.size.width  = theScrollView.frame.size.width  / scale;

    // choose an origin so as to get the right center.
    zoomRect.origin.x = center.x - (zoomRect.size.width  / 2.0);
    zoomRect.origin.y = center.y - (zoomRect.size.height / 2.0);

    return zoomRect;
}

-(void)lockZoom
{
    self.maximumZoomScale = self.scrollView.maximumZoomScale;
    self.minimumZoomScale = self.scrollView.minimumZoomScale;

    self.scrollView.maximumZoomScale = self.currentZoomScale;
    self.scrollView.minimumZoomScale = self.currentZoomScale;
}

-(void)unlockZoom
{
    self.scrollView.maximumZoomScale = self.maximumZoomScale;
    self.scrollView.minimumZoomScale = self.minimumZoomScale;
}

- (void)performBlock:(void(^)(void))animations animated:(BOOL)animated {
    if (animated) {
        // This value was found for the specific animations I'm handling by
        // breakpointing the native animation and investigating
        // the CABasicAnimation object. It also uses the standard "Ease" curve.
        [UIView animateWithDuration:0.3 animations:animations];
    } else {
        animations();
    }
}

- (void)zoomToScale:(float)scale center:(CGPoint)center animated:(BOOL)animated {
	[self unlockZoom];
	self.currentZoomScale = scale;
	CGRect zoomRect = [self zoomRectForScrollView:self.scrollView withScale:scale withCenter:center];

    [self performBlock:^{
        [self.scrollView zoomToRect:zoomRect animated:NO];
        [self updateBoardPositionAnimated:NO];
    } animated:animated];
    
	[self lockZoom];
}

- (void)updateBoardPositionAnimated:(BOOL)animated {
    if (self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        // Insets keep the zoomed board centered when UIScrollView settles its offset.
        CGSize boardSize = self.boardView.frame.size;
        CGSize viewportSize = self.scrollView.bounds.size;
        CGFloat horizontal = MAX(0, (viewportSize.width - boardSize.width) / 2.0);
        CGFloat vertical = MAX(0, (viewportSize.height - boardSize.height) / 2.0);
        UIEdgeInsets insets = UIEdgeInsetsMake(vertical, horizontal, vertical, horizontal);
        if (!UIEdgeInsetsEqualToEdgeInsets(insets, self.scrollView.contentInset)) {
            self.scrollView.contentInset = insets;
        }

        CGPoint offset = self.scrollView.contentOffset;
        if (boardSize.width <= viewportSize.width) {
            offset.x = -horizontal;
        }
        if (boardSize.height <= viewportSize.height) {
            offset.y = -vertical;
        }
        [self.scrollView setContentOffset:offset animated:animated];
        return;
    }

    // Center the board view in the scroll view if it's smaller than the scroll view
    CGPoint contentOffset = self.scrollView.contentOffset;
    if (self.scrollView.contentSize.width < self.scrollView.bounds.size.width) {
        contentOffset.x = -(self.scrollView.bounds.size.width - self.scrollView.contentSize.width) / 2;
    }
    
    CGFloat minimumVisiblePoint = self.topLayoutGuide.length;
    CGFloat maximumVisiblePoint = self.bottomBar.frame.origin.y;
    CGFloat visibleHeight = maximumVisiblePoint - minimumVisiblePoint;
    
    if (self.scrollView.contentSize.height < visibleHeight) {
        contentOffset.y = - minimumVisiblePoint - (visibleHeight - self.scrollView.contentSize.height) / 2 ;
    }
    [self.scrollView setContentOffset:contentOffset animated:animated];
}

- (void)zoomIn:(CGPoint)center {
    [self zoomToScale:[self zoomInScale] center:center animated:YES];
    [self setBoardState:kBoardStateZoomedIn];
    self.scrollView.scrollEnabled = YES;
}

- (void)zoomOut:(CGPoint)center {
	self.boardState = kBoardStateZoomedOut;
	if (self.currentZoomScale != 0.5) {
		[self zoomToScale:0.5 center:center animated:YES];
        self.scrollView.scrollEnabled = NO;
	}
	[self updateUI];
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView
{
    return self.boardView;
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
    if (self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        [self updateBoardPositionAnimated:NO];
    }
}

#pragma mark - Toolbar actions

- (IBAction)zoomOut {
	[self zoomOut:self.boardView.center];
}

- (IBAction)undoMove {
	[self.board undoLastMove];
	[self updateUI];
}

- (IBAction)confirmMove {
    self.spinner.label.text = @"Submitting…";
    [self.spinner show];
	self.confirmButton.enabled = NO;
    
	NSString *reply = self.messageView.reply;
    
    void (^onSuccess)(void) = ^() {
		[self didPlayMove];
	};
    
	if ([self.board beginningOfHandicapGame]) {
        [[GenericGameServer sharedGameServer] playHandicapStones:[self.board handicapStones] comment:reply game:self.game onSuccess:onSuccess onError:^(NSError *error) {
            [self.spinner dismiss:YES];
        }];
	} else if ([self.board gameEnded]) {
		[[GenericGameServer sharedGameServer] markDeadStones:[self.board changedStones] moveNumber:[self.board moveNumber] comment:reply game:self.game onSuccess:onSuccess onError:^(NSError *error) {
            [self.spinner dismiss:YES];
        }];
	} else {
		[[GenericGameServer sharedGameServer] playMove:[self.board currentMove] lastMove:[self.board lastMove] moveNumber:[self.board moveNumber] comment:reply game:self.game onSuccess:onSuccess onError:^(NSError *error) {
            [self.spinner dismiss:YES];
        }];
	}

    [self willPlayMove]; // pop the view controller immediately for speed
}

- (IBAction)pass {
	[self.board pass];
	[self updateUI];
}

- (IBAction)resign {
	[self.board resign];
	[self updateUI];
}

- (IBAction)showPassResignPanel:(id)sender {
    UIAlertController *alertController = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    
    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
    }];
    [alertController addAction:cancelAction];
    
    UIAlertAction *passAction = [UIAlertAction actionWithTitle:@"Pass" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self pass];
    }];
    [alertController addAction:passAction];
    
    UIAlertAction *resignAction = [UIAlertAction actionWithTitle:@"Resign" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self resign];
    }];
    [alertController addAction:resignAction];
    
    [self presentViewController:alertController animated:YES completion:^{}];
}

- (IBAction)showMessageWindow {
	[self.navigationController.view addSubview:self.messageView];
	[self.messageView show:^() {
		[self updateMessageState];
	}];
}

- (IBAction)share:(id)sender {
    if (!self.shareController && !self.sgfShareOperation) {
        
        UIActivityIndicatorView *activityIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        UIBarButtonItem *activityIndicatorButton = [[UIBarButtonItem alloc] initWithCustomView:activityIndicator];
        activityIndicatorButton.width = self.shareButton.width;
        [self replaceToolbarItemAtIndex:3 withItem:activityIndicatorButton];
        [activityIndicator startAnimating];
        
        self.sgfShareOperation = [NSBlockOperation blockOperationWithBlock:^{
            NSError *writeError;
            NSString *tmpFilename = [NSString stringWithFormat:@"dgs-game-%d-%d.sgf", self.game.gameId, self.board.moveNumber];
            NSString *tmpFileFullPath = [NSTemporaryDirectory() stringByAppendingPathComponent:tmpFilename];
            
            if (!self.sgfShareOperation.isCancelled) {
                if (![self.game.sgfString writeToFile:tmpFileFullPath atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
                    NSLog(@"Error writing sgf file: %@", writeError.localizedDescription);
                }
            }
            
            if (!self.sgfShareOperation.isCancelled) {
                self.shareController = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:tmpFileFullPath]];
            }
            
            [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                [self replaceToolbarItemAtIndex:3 withItem:self.shareButton];
            }];
            
            if (!self.sgfShareOperation.isCancelled) {
                [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                    self.sgfShareOperation = nil;
                    [self share:sender];
                }];
            }
            self.sgfShareOperation = nil;
        }];
        [self.sgfShareQueue addOperation:self.sgfShareOperation];
    }
    [self.shareController presentOptionsMenuFromBarButtonItem:sender animated:YES];
}

- (IBAction)goToBeginning:(id)sender {
    [self.board goToBeginning];
    [self updateUI];
}

- (IBAction)goToCurrentMove:(id)sender {
    [self.board goToCurrentMove];
    [self updateUI];
}

- (IBAction)goToPreviousMove:(id)sender {
    [self.board goToPreviousMove];
    [self updateUI];
}

- (IBAction)goToNextMove:(id)sender {
    [self.board goToNextMove];
    
    if ([self.board atCurrentMove]) {
        [self.resignInteractionTimer invalidate];
        self.resignInteractionTimer = [NSTimer scheduledTimerWithTimeInterval:kDefaultResignTimerLength block:^(NSTimer *timer) {
            self.resignInteractionTimer = nil;
            [self updateUI];
        } repeats:NO];
    }
    
    [self updateUI];
}

#pragma mark - Playing moves

- (void)handleGoBoardTouch:(UITapGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateEnded) {
        
        BOOL canPlaceStones = [self.board canPlayMove] || [self.board gameEnded];
        
        BOOL canZoomIn = canPlaceStones || [self.board beforeCurrentMove] || self.readOnly;
        BOOL shouldZoomIn = ![self isSmallBoard] && self.boardState == kBoardStateZoomedOut && canZoomIn;
        
        BOOL isZoomedIn = [self isSmallBoard] || self.boardState == kBoardStateZoomedIn;
        BOOL canPlayOrMarkStones = !self.readOnly && canPlaceStones && isZoomedIn;
        
        if (shouldZoomIn) {
            [self zoomIn:[sender locationInView:self.boardView]];
            [self.resignButton setEnabled:NO];
            [self.navigationItem setRightBarButtonItem:self.zoomOutButton animated:YES];
        } else if (canPlayOrMarkStones) {
            BOOL markedDeadStones = [self.board gameEnded] && [self.boardView markDeadStonesAtPoint:[sender locationInView:self.boardView]];
            
            BOOL playedStone = !markedDeadStones && [self.boardView playStoneAtPoint:[sender locationInView:self.boardView]];
            if (markedDeadStones || playedStone) {
                [self zoomOut:[sender locationInView:self.boardView]];
            }
        }
    }
}

- (void)willPlayMove {
    [self.spinner dismiss:YES];
	[self.navigationController popViewControllerAnimated:YES];
}

- (void)didPlayMove {
    [[DGSPushServer sharedPushServer] playMoveInGame:self.game completionHandler:^{} errorHandler:^(NSError *error) { }];
}

#pragma mark - Memory management

- (void)didReceiveMemoryWarning {
    // Releases the view if it doesn't have a superview.
    [super didReceiveMemoryWarning];

    // Release any cached data, images, etc that aren't in use.
}
@end
