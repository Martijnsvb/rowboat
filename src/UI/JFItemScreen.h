#import "JFScreen.h"
#import "JFItem.h"

/// Details of a movie, episode or series, with Play / Resume / Watched buttons.
/// Series show their seasons; episodes show the other episodes of their season.
@interface JFItemScreen : JFScreen
- (instancetype)initWithItem:(JFItem *)item;
@end
