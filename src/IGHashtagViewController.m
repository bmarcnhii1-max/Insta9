#import "IGHashtagViewController.h"
#import "IGAPIClient.h"
#import "IGErrorText.h"
#import "IGImageLoader.h"
#import "IGMediaDetailViewController.h"
#import "IGTheme.h"

@interface IGHashtagViewController () <UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, copy) NSString *tag;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) NSArray *medias;
@property (nonatomic, assign) BOOL loading;
@end

@implementation IGHashtagViewController

- (instancetype)initWithTag:(NSString *)tag {
    self = [super init];
    if (self) _tag = [tag copy];
    if ([self respondsToSelector:@selector(setHidesBottomBarWhenPushed:)]) self.hidesBottomBarWhenPushed = YES;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSString *title = [NSString stringWithFormat:@"#%@", self.tag ?: @""];
    self.title = title;
    self.navigationItem.titleView = [IGTheme titleViewWithText:title];
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.medias = @[];

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 2;
    layout.minimumLineSpacing = 2;
    self.collectionView = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:layout];
    self.collectionView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.collectionView.backgroundColor = [IGTheme backgroundColor];
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"IGTagGridCell"];
    [self.view addSubview:self.collectionView];

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    [self.collectionView addSubview:self.refreshControl];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, MAX(10, self.view.bounds.size.width - 40), 60)];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [IGTheme textSecondaryColor];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.font = [IGTheme bodyFont];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.statusLabel.text = @"Загружаю посты…";
    [self.view addSubview:self.statusLabel];

    [self reload];
}

- (void)reload {
    if (self.loading) { [self.refreshControl endRefreshing]; return; }
    self.loading = YES;
    __weak typeof(self) weakSelf = self;
    [[IGAPIClient sharedClient] fetchHashtagMedias:self.tag maxId:@"" completion:^(NSArray *medias, NSString *nextMaxId, NSError *error) {
        weakSelf.loading = NO;
        [weakSelf.refreshControl endRefreshing];
        if (error) {
            weakSelf.statusLabel.text = IGLocalizedErrorText(error);
            weakSelf.statusLabel.hidden = [weakSelf.medias count] > 0;
            return;
        }
        weakSelf.medias = medias ?: @[];
        weakSelf.statusLabel.hidden = [weakSelf.medias count] > 0;
        if ([weakSelf.medias count] == 0) weakSelf.statusLabel.text = @"Постов с этим хэштегом не нашлось";
        [weakSelf.collectionView reloadData];
    }];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return [self.medias count];
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    CGFloat gridWidth = collectionView.bounds.size.width;
    NSInteger columns = gridWidth >= 700 ? 4 : 3;
    CGFloat side = floor((gridWidth - (columns - 1) * 2) / (CGFloat)columns);
    return CGSizeMake(side, side);
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"IGTagGridCell" forIndexPath:indexPath];
    IGMedia *media = self.medias[indexPath.row];
    UIImageView *imageView = (UIImageView *)[cell.contentView viewWithTag:200];
    if (!imageView) {
        imageView = [[UIImageView alloc] init];
        imageView.tag = 200;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.clipsToBounds = YES;
        imageView.backgroundColor = [IGTheme borderColor];
        [cell.contentView addSubview:imageView];
    }
    imageView.frame = cell.contentView.bounds;
    imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    imageView.image = nil;
    imageView.accessibilityIdentifier = media.pk;
    if ([media.imageURL length] > 0) {
        __weak UIImageView *weakImage = imageView;
        NSString *pk = media.pk;
        [[IGImageLoader sharedLoader] loadImageForURL:media.imageURL maxPixel:512 completion:^(UIImage *image) {
            if ([weakImage.accessibilityIdentifier isEqualToString:pk]) weakImage.image = image;
        }];
    }
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    IGMedia *media = self.medias[indexPath.row];
    IGMediaDetailViewController *detail = [[IGMediaDetailViewController alloc] initWithMedia:media];
    [self.navigationController pushViewController:detail animated:YES];
}

@end