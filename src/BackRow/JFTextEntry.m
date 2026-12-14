#import "JFTextEntry.h"
#import "JFBackRow.h"
#import "JFLog.h"

@interface NSObject (JFTextEntryPrivate)
- (id)initWithTextEntryStyle:(int)style;
- (void)setTextFieldDelegate:(id)delegate;
- (void)setInitialTextEntryText:(NSString *)text;
- (void)setTextEntryTextFieldLabel:(NSString *)label;
- (void)setFootnoteText:(NSString *)text withAttributes:(NSDictionary *)attributes;
- (NSString *)stringValue;
- (NSDictionary *)summaryFootnoteAttributes;
@end

/// Open keyboards. BackRow keeps its text field delegate weakly, so this list
/// keeps each entry alive while its screen is on the stack.
static NSMutableArray *JFLiveEntries(void) {
    static NSMutableArray *entries;
    if (!entries) entries = [NSMutableArray array];
    return entries;
}

/// Forgets entries whose keyboard is no longer on the stack.
static void JFPruneEntries(id stack) {
    NSArray *controllers = [stack respondsToSelector:@selector(controllers)] ? [stack controllers] : nil;
    if (!controllers) return;
    NSMutableArray *entries = JFLiveEntries();
    for (JFTextEntry *entry in [entries copy]) {
        if ([controllers indexOfObjectIdenticalTo:entry.controller] == NSNotFound) [entries removeObject:entry];
    }
}

@implementation JFTextEntry {
    JFTextEntryDone _onDone;
    NSDate *_openedAt;
    NSDate *_submittedAt;
}

+ (JFTextEntry *)pushWithTitle:(NSString *)title label:(NSString *)label text:(NSString *)text
                      footnote:(NSString *)footnote onDone:(JFTextEntryDone)onDone {
    Class cls = objc_getClass("BRTextEntryController");
    id stack = JFApplicationStack();
    if (!cls || !stack) {
        JFLog(@"text entry: BRTextEntryController unavailable");
        return nil;
    }
    JFPruneEntries(stack);
    // Plain -init returns nil; style 4 is what the Wi-Fi network name screen
    // (ATVAPNameEntryController) uses: letters, digits and symbols.
    id controller = [[cls alloc] initWithTextEntryStyle:4];
    if (!controller) {
        JFLog(@"text entry: could not create the keyboard screen");
        return nil;
    }
    JFTextEntry *entry = [[JFTextEntry alloc] init];
    entry->_controller = controller;
    entry->_onDone = [onDone copy];
    [JFLiveEntries() addObject:entry];
    if (title) [controller setTitle:title];
    if (label && [controller respondsToSelector:@selector(setTextEntryTextFieldLabel:)]) {
        [controller setTextEntryTextFieldLabel:label];
    }
    if (text.length && [controller respondsToSelector:@selector(setInitialTextEntryText:)]) {
        [controller setInitialTextEntryText:text];
    }
    [controller setTextFieldDelegate:entry];
    [entry setFootnote:footnote];
    entry->_openedAt = [NSDate date];
    [stack pushController:controller];
    JFLog(@"text entry: opened (%@)", title);
    return entry;
}

- (void)setFootnote:(NSString *)footnote {
    if (![_controller respondsToSelector:@selector(setFootnoteText:withAttributes:)]) return;
    id theme = [objc_getClass("BRThemeInfo") performSelector:@selector(sharedTheme)];
    NSDictionary *attributes = [theme respondsToSelector:@selector(summaryFootnoteAttributes)]
        ? [theme summaryFootnoteAttributes] : nil;
    if (attributes) {
        [_controller setFootnoteText:footnote ?: @"" withAttributes:attributes];
    }
}

- (void)dismiss {
    id stack = [_controller stack] ?: JFApplicationStack();
    NSArray *controllers = [stack respondsToSelector:@selector(controllers)] ? [stack controllers] : nil;
    NSUInteger index = [controllers indexOfObjectIdenticalTo:_controller];
    if (index == NSNotFound) return;
    if (index > 0) {
        [stack popToController:controllers[index - 1]];
    } else {
        [stack popController];
    }
}

+ (BOOL)isAppTextEntry:(id)controller {
    for (JFTextEntry *entry in JFLiveEntries()) {
        if (controller && entry.controller == controller) return YES;
    }
    return NO;
}

// BRTextFieldDelegate
- (void)textDidChange:(id)field {
}

- (void)textDidEndEditing:(id)field {
    // The Select press that opened this screen ends with a release, which the
    // keyboard takes as Submit: ignore that one.
    if (-[_openedAt timeIntervalSinceNow] < 0.6) {
        JFLogDebug(@"text entry: ignored the submit from the press that opened it");
        return;
    }
    // BackRow reports one Submit press twice; act on it once.
    if (_submittedAt && -[_submittedAt timeIntervalSinceNow] < 0.5) return;
    _submittedAt = [NSDate date];
    NSString *text = [field respondsToSelector:@selector(stringValue)] ? [field stringValue] : nil;
    JFLogDebug(@"text entry: submitted %lu characters", (unsigned long)text.length);
    if (_onDone) _onDone(self, text ?: @"");
}

@end
