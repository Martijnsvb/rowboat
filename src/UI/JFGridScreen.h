#import "JFScreen.h"
#import "JFItem.h"

typedef void (^JFPageCompletion)(NSArray *items, NSInteger total, NSError *error);
typedef void (^JFPageLoader)(NSInteger startIndex, NSInteger limit, JFPageCompletion completion);

/// A titled grid of items loaded page by page: a library, folder or season.
@interface JFGridScreen : JFScreen

/// Children of a library, folder or box set, sorted by name.
+ (instancetype)screenForFolder:(JFItem *)folder;
/// Episodes of one season.
+ (instancetype)screenForSeason:(JFItem *)season;
/// Library by id, for the main-menu categories.
+ (instancetype)screenForLibraryId:(NSString *)libraryId name:(NSString *)name collectionType:(NSString *)collectionType;

- (instancetype)initWithTitle:(NSString *)title shape:(JFImageShape)shape loader:(JFPageLoader)loader;
@property (nonatomic) BOOL showsSeriesTitle;

@end

/// The screen that opens when an item is selected anywhere.
JFScreen *JFScreenForItem(JFItem *item);
/// Wraps a screen that needs a signed-in user: shows Quick Connect first if needed.
JFScreen *JFSignedInScreen(JFScreen *(^make)(void));
