#import <UIKit/UIKit.h>
#include <stdbool.h>
#include <stdint.h>

extern UIView *garnet_ios_surface(void);
typedef bool (*Activation)(uint64_t);
typedef bool (*Edit)(const char *, int32_t, int32_t, const char *);

@interface GarnetAccessibilityElement : UIAccessibilityElement
@property(nonatomic) uint64_t identifier;
@property(nonatomic) BOOL enabled;
@property(nonatomic) Activation activate;
@end

@implementation GarnetAccessibilityElement
- (BOOL)accessibilityActivate { return self.enabled && self.activate && self.activate(self.identifier); }
@end

@interface GarnetTextDelegate : NSObject <UITextViewDelegate>
@property(nonatomic) Edit callback;
@property(nonatomic) BOOL multiline;
@property(nonatomic) BOOL updating;
@property(nonatomic, copy) NSString *acceptedText;
@property(nonatomic) NSRange acceptedSelection;
@end

@implementation GarnetTextDelegate
- (void)textViewDidChangeSelection:(UITextView *)view { [self report:view]; }
- (void)textViewDidChange:(UITextView *)view { [self report:view]; }

- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (!self.multiline && [text isEqualToString:@"\n"]) {
        [view resignFirstResponder];
        return NO;
    }
    return YES;
}

- (void)report:(UITextView *)view {
    if (self.updating || !self.callback) return;
    NSString *value = view.text ?: @"";
    NSString *marked = nil;
    NSRange selected = view.selectedRange;
    UITextRange *composition = view.markedTextRange;
    if (composition) {
        NSInteger start = [view offsetFromPosition:view.beginningOfDocument toPosition:composition.start];
        NSInteger end = [view offsetFromPosition:view.beginningOfDocument toPosition:composition.end];
        if (start >= 0 && end >= start && (NSUInteger)end <= value.length) {
            NSRange range = NSMakeRange((NSUInteger)start, (NSUInteger)(end - start));
            marked = [value substringWithRange:range];
            value = [value stringByReplacingCharactersInRange:range withString:@""];
            selected = NSMakeRange((NSUInteger)start, 0);
        }
    }
    if (NSMaxRange(selected) > value.length) return;
    int32_t first = (int32_t)[[value substringToIndex:selected.location] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    int32_t last = (int32_t)[[value substringToIndex:NSMaxRange(selected)] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (self.callback(value.UTF8String, first, last, marked.UTF8String)) {
        self.acceptedText = view.text;
        self.acceptedSelection = view.selectedRange;
    } else {
        self.updating = YES;
        view.text = self.acceptedText;
        view.selectedRange = self.acceptedSelection;
        self.updating = NO;
    }
}
@end

static __weak UIView *previousSurface;
static NSDictionary<NSNumber *, GarnetAccessibilityElement *> *elements;
static NSMutableDictionary<NSNumber *, GarnetAccessibilityElement *> *nextElements;
static NSMutableArray *nextOrder;
static Activation activation;
static UITextView *editor;
static GarnetTextDelegate *textDelegate;

bool garnet_ios_accessibility_begin(Activation callback) {
    UIView *surface = garnet_ios_surface();
    if (!surface) return false;
    if (surface != previousSurface) {
        previousSurface = surface;
        elements = nil;
    }
    nextElements = [NSMutableDictionary new];
    nextOrder = [NSMutableArray new];
    activation = callback;
    return true;
}

void garnet_ios_accessibility_add(uint64_t identifier, const char *label, const char *value, int32_t role, bool enabled,
    float x, float y, float width, float height) {
    NSNumber *key = @(identifier);
    GarnetAccessibilityElement *element = elements[key];
    if (!element) element = [[GarnetAccessibilityElement alloc] initWithAccessibilityContainer:garnet_ios_surface()];
    element.identifier = identifier;
    element.accessibilityLabel = @(label);
    element.accessibilityValue = @(value);
    element.accessibilityFrameInContainerSpace = CGRectMake(x, y, width, height);
    UIAccessibilityTraits traits = role == 1 ? UIAccessibilityTraitStaticText : role == 2 ? UIAccessibilityTraitButton : UIAccessibilityTraitNone;
    element.accessibilityTraits = enabled ? traits : traits | UIAccessibilityTraitNotEnabled;
    element.enabled = enabled;
    element.activate = activation;
    nextElements[key] = element;
    [nextOrder addObject:element];
}

void garnet_ios_accessibility_end(void) {
    if (editor) [nextOrder addObject:editor];
    garnet_ios_surface().accessibilityElements = nextOrder;
    elements = nextElements;
    nextElements = nil;
    nextOrder = nil;
}

void garnet_ios_text_close(void) {
    editor.delegate = nil;
    [editor resignFirstResponder];
    [editor removeFromSuperview];
    editor = nil;
    textDelegate = nil;
}

bool garnet_ios_text_open(const char *value, int32_t first, int32_t last, bool multiline,
    float x, float y, float width, float height, Edit callback) {
    UIView *surface = garnet_ios_surface();
    if (!surface || !value || first < 0 || last < first || (size_t)last > strlen(value) || !(width > 0 && height > 0)) return false;
    garnet_ios_text_close();
    editor = [[UITextView alloc] initWithFrame:CGRectMake(x, y, width, height)];
    editor.text = @(value);
    editor.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    NSString *before = [[NSString alloc] initWithBytes:value length:(NSUInteger)first encoding:NSUTF8StringEncoding];
    NSString *selection = [[NSString alloc] initWithBytes:value + first length:(NSUInteger)(last - first) encoding:NSUTF8StringEncoding];
    editor.selectedRange = NSMakeRange(before.length, selection.length);
    textDelegate = [GarnetTextDelegate new];
    textDelegate.callback = callback;
    textDelegate.multiline = multiline;
    textDelegate.acceptedText = editor.text;
    textDelegate.acceptedSelection = editor.selectedRange;
    editor.delegate = textDelegate;
    [surface addSubview:editor];
    if ([editor becomeFirstResponder]) return true;
    garnet_ios_text_close();
    return false;
}
