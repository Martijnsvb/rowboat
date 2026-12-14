#import <Foundation/Foundation.h>

@class JFTextEntry;
typedef void (^JFTextEntryDone)(JFTextEntry *entry, NSString *text);

/// The Apple TV's own keyboard screen (BackRow's BRTextEntryController): the
/// same layout as Wi-Fi passwords and search, and typing from the Remote app works.
@interface JFTextEntry : NSObject
/// Pushes the keyboard on the app's controller stack. `onDone` runs on the
/// main queue when the user submits; the screen stays until -dismiss.
+ (JFTextEntry *)pushWithTitle:(NSString *)title label:(NSString *)label text:(NSString *)text
                      footnote:(NSString *)footnote onDone:(JFTextEntryDone)onDone;
/// The line under the keyboard (a hint, or why the text was not accepted).
- (void)setFootnote:(NSString *)footnote;
/// Pops the keyboard (and anything pushed above it).
- (void)dismiss;
@property (nonatomic, readonly) id controller;
/// YES for a keyboard screen this app pushed.
+ (BOOL)isAppTextEntry:(id)controller;
@end
