#import <UIKit/UIKit.h>
#import <BedrockBootstrap/BedrockBootstrap.h>

@interface BIDiagnosticViewController : UIViewController
@property(nonatomic, strong) UILabel *frameworkValue;
@property(nonatomic, strong) UILabel *modCountValue;
@property(nonatomic, strong) UILabel *integrationValue;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UILabel *lifecycleValue;
@end

@implementation BIDiagnosticViewController

- (UILabel *)makeLabelWithText:(NSString *)text font:(UIFont *)font {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = font;
    label.numberOfLines = 0;
    label.adjustsFontForContentSizeCategory = YES;
    return label;
}

- (UIButton *)makeButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIView *)spacer:(CGFloat)height {
    UIView *view = [[UIView alloc] init];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
    return view;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *title = [self makeLabelWithText:@"Bedrock Bootstrap\n診断" font:[UIFont preferredFontForTextStyle:UIFontTextStyleLargeTitle]];
    title.font = [UIFont boldSystemFontOfSize:32];
    UILabel *subtitle = [self makeLabelWithText:@"これはBootstrap単体の診断アプリです。Minecraft本体には接続していません。" font:[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]];

    UILabel *frameworkTitle = [self makeLabelWithText:@"Bootstrap Framework" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
    self.frameworkValue = [self makeLabelWithText:@"確認中…" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];
    UILabel *modsTitle = [self makeLabelWithText:@"有効なネイティブMOD" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
    self.modCountValue = [self makeLabelWithText:@"確認中…" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];
    UILabel *integrationTitle = [self makeLabelWithText:@"Minecraft接続" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
    self.integrationValue = [self makeLabelWithText:@"未接続（診断アプリの対象外）" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];
    self.lifecycleValue = [self makeLabelWithText:@"テストMOD: 起動時ロード待機中" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];
    self.detailLabel = [self makeLabelWithText:@"テストMODのFrameworkロードとライフサイクルを検証します。MinecraftのゲームAPIやフックは対象外です。" font:[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]];
    self.detailLabel.textColor = [UIColor secondaryLabelColor];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, subtitle, [self spacer:8],
        frameworkTitle, self.frameworkValue, [self spacer:8],
        modsTitle, self.modCountValue, [self spacer:8],
        integrationTitle, self.integrationValue, [self spacer:8],
        self.lifecycleValue,
        [self makeButton:@"テストMODを停止" action:@selector(disableTestMod)],
        [self makeButton:@"テストMODを再読み込み" action:@selector(reloadTestMod)],
        self.detailLabel,
        [self makeButton:@"状態を再確認" action:@selector(refreshStatus)]
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 10;

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [self.view addSubview:scroll];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-24]
    ]];

    [self refreshStatus];
    [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(refreshStatus) userInfo:nil repeats:YES];
}

- (void)refreshStatus {
    uint32_t count = BIModBootstrapLoadedCount();
    self.frameworkValue.text = @"組み込みFrameworkからAPI応答あり";
    self.frameworkValue.textColor = [UIColor systemGreenColor];
    self.modCountValue.text = [NSString stringWithFormat:@"%u 件", count];
    self.integrationValue.text = @"未接続（Minecraft側の改変・起動は行っていません）";
    self.lifecycleValue.text = count > 0 ? @"テストMOD: 有効（load / enable 完了）" : @"テストMOD: 停止中（有効数 0）";
    const char *lastError = BIModBootstrapLastErrorMessage();
    NSString *diagnostic = lastError != NULL
        ? [NSString stringWithUTF8String:lastError]
        : @"診断情報なし";
    self.detailLabel.text = count > 0
        ? @"Bootstrapが同梱HelloMod.frameworkをロードし、load / enableコールバックが成功しました。Minecraft内部で動作している意味ではありません。"
        : [NSString stringWithFormat:@"有効なMODはありません。再読み込みでロードし、停止でdisable / unloadを実行できます。\n\n直近の診断: %@", diagnostic];
}

- (void)disableTestMod {
    BIModBootstrapDisableAll();
    [self refreshStatus];
}

- (void)reloadTestMod {
    NSURL *frameworksURL = [[[NSBundle mainBundle] bundleURL] URLByAppendingPathComponent:@"Frameworks" isDirectory:YES];
    NSURL *frameworkURL = [frameworksURL URLByAppendingPathComponent:@"HelloMod.framework" isDirectory:YES];
    BIModResult result = BIModBootstrapLoadFramework((__bridge CFURLRef)frameworkURL);
    [self refreshStatus];
    if (result != BI_MOD_OK) {
        const char *lastError = BIModBootstrapLastErrorMessage();
        NSString *diagnostic = lastError != NULL ? [NSString stringWithUTF8String:lastError] : @"詳細なし";
        self.detailLabel.text = [NSString stringWithFormat:@"テストMODの読み込み失敗。Bootstrap result code: %d\n原因: %@\n探索先: %@", (int)result, diagnostic, frameworkURL.path];
    }
}

@end

@interface BIDiagnosticAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation BIDiagnosticAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application;
    (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [[BIDiagnosticViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([BIDiagnosticAppDelegate class]));
    }
}
