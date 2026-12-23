#import <UIKit/UIKit.h>
@interface LWRPhotoListController : UITableViewController
// nil means manage imported files; callback means choose a file, or nil for automatic.
@property (nonatomic, copy) void (^onChoose)(NSString *);
@end
NSArray<NSString *> *LWRPhotoNames(void);
UIImage *LWRPhotoThumbnail(NSString *name, CGFloat maxPixel);

NSString *LWRImportPhotoURL(NSURL *url);
UIViewController *LWRPhotoEditor(NSString *name);
