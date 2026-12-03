import Foundation

/// Orchestre le rangement automatique (issue #45) : analyse par le modÃ¨le actif,
/// plan Ã  valider ligne par ligne (jamais de dÃ©placement silencieux), application
/// et annulation complÃ¨te via un instantanÃ© (fig. 2 et fig. 3 de la maquette).
@MainActor
final class AutoSortCoordinator: ObservableObject {
    enum State: Equatable {
        case idle
        case analyzing
        case planReady
        case error(String)
        case applied(appliedCount: Int)
    }

    @Published private(set) var state: State = .idle
    @Published var plan: AutoSortPlan?
    @Published var settings: AutoSortSettings

    private let store: AppStore
    private let makeClassifier: () -> AutoSortClassifier?
    private var lastSnapshot: AutoSortSnapshot?
    private let defaults: UserDefaults

    init(store: AppStore, makeClassifier: @escaping () -> AutoSortClassifier?,
         defaults: UserDefaults = .standard) {
        self.store = store
        self.makeClassifier = makeClassifier
        self.defaults = defaults
        self.settings = AutoSortSettings.load(defaults)
    }

    var unfiledConversations: [Conversation] {
        let folderIDs = Set((store.data.folders ?? []).map { $0.id })
        return store.data.conversations.filter { $0.folderID.map(folderIDs.contains) != true }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var unfiledCount: Int { unfiledConversations.count }

    var folders: [ConversationFolder] { store.data.folders ?? [] }

    /// Le point rouge reste tant que la fonctionnalitÃ© n'a jamais servi (fig. 1).
    var showRedDot: Bool { unfiledCount > 0 && !settings.hasEverApplied }

    func saveSettings() {
        settings.save(defaults)
    }

    func buildPlan() async {
        guard case .idle = state, let classifier = makeClassifier() else { return }
        state = .analyzing
        do {
            let plan = try await classifier.proposePlan(
                conversations: unfiledConversations,
                 existingFolders: store.data.folders ?? [],
                 depth: settings.depth)
             self.plan = plan
             state = .planReady
        } catch {
            state = .error(error.localisedDescription)
        }
    }

    func dismissPlan() {
        plan = nil
        state = .idle
    }

    /// Applique uniquement les lignes cochÃ©es. Rien n'est dÃ©placÃ© sans le bouton Â» Ranger Â».
    func applyChecked() {
        guard case .planReady = state, var plan = plan else { return }
        let snapshot = AutoSortS[˜\Úİ
ˆ›Û\œÎˆİÜ™K™]K™›Û\œÈÏÈ×KˆÛÛ™\œØ][Û‘›Û\’QÎˆXİ[Û˜\J[š\]YRÙ^\ÕÚ]˜[Y\Î‚ˆİÜ™K™]K˜ÛÛ™\œØ][ÛœË›X\È
	šY]ZYİš[™Ë	™›Û\’QË]ZYİš[™ÊHJJBˆ\İÖæ6†÷BÒ6æ:İ‚ˆËÈKˆÜ°êX][ÛœÈHÜÜÚY\œÈ
Û0êHH[ˆOˆURQ°êY[
K‚ˆ˜\ˆÙ^UÒQˆÔİš[™ÎˆURQHHÎ—Bˆ›ÜˆXİ[Ûˆ[ˆ[‹˜ÚXÚÙY›Û\Xİ[ÛœÈÂˆYˆØ\ÙH˜Ü™X]J]Ù^K]˜[YKÊHHXİ[Û‹šÚ[™ÂˆYˆ]YHİÜ™K˜Ü™X]Q›Û\Š˜[YNˆ˜[YJHÈÙ^UÒQÚÙ^WHHYBˆBˆBˆËÈ‹ˆ™[›Û[XYÙ\È
İZ›İ\œÈ›ÜÜğê\Ë˜[XZ\ÈÚ[[˜ÚY]^
K‚ˆ›ÜˆXİ[Ûˆ[ˆ[‹˜ÚÚÙY›Û\Xİ[ÛœÈÂˆYˆØ\ÙHœ™[˜[YJ]›Û\’Q]™]Ó˜[YJHHXİ[Û‹šÚ[™ÂˆÈHİÜ™Kœ™[˜[YQ›Û\Š›Û\’Q˜[YNˆ™]Ó˜[YJBˆBˆBˆËÈËˆ\XÙ[Y[ÈHÛÛ™\œØ][ÛœÈÛØÚ0êY\Ë‚ˆ][İ™\ÈH[‹˜ÚXÚÙY[İ™\Âˆ]RQHXİ[Û˜\J[š\]YRÙ^\ÕÚ]˜[Y\ÎˆİÜ™K™]K˜ÛÛ™\œØ][ÛœË›X\È
	šY	
HJBˆ›Üˆ[İ™H[ˆ[İ™\ÈÂˆİX\™]ÛÛ™\œØ][ÛˆHRQÛ[İ™K˜ÛÛ™\œØ][Û’QH[ÙHÈÛÛ[YHBˆ]\™Ù]ˆURQÈHÂˆİX\™]Ù^HH[İ™K™›Û\’Ù^H[ÙHÈ™]\›ˆš[BˆYˆ]YHÚÙ^UÒQÚÙ^WHÈ™]\›ˆYBˆ™]\›ˆURQ
]ZYİš[™ÎˆÙ^JBˆJ
BˆYˆÛÛ™\œØ][Û‹™›Û\’QOH\™Ù]ÂˆÈHİÜ™K›[İ™PÛÛ™\œØ][ÛœÊYÎˆÛ[İ™K˜ÛÛ™\œØ][Û’QKÎˆ\™Ù]
BˆBˆBˆËÈ\È™\\™[YÙ\ÈÛÛ[œ™YÚ\İ°ê\È[œÈHÚYXØ\ˆ
›Ú\ˆİZYH	Ú[0êYÜ˜][Ûˆİ\ˆH\™[Q˜]YŠK‚ˆ\œÚ\İ™\\™[Ê[‹Ù^UÒQˆÙ^UÒQ
B‚ˆ˜\ˆ\]YHÙ][™ÜÂˆ\]Yš\Ñ]™\\YYHYBˆÙ][™ÜÈH\]YˆØ]™TÙ][™ÜÊ
BˆÈHİÜ™Kœ\œÚ\İ

Bˆİ]HH˜\YY
\YYÛİ[ˆ[İ™\Ë˜Ûİ[
BˆB‚ˆËËÈ[›[][ÛˆÛÛ\0êHˆ™\İ]\˜][ÛœÈ\ÈÜÜÚY\œÈ]\È˜]XÚ[Y[È	Ø]˜[H[ˆ
šYËˆÊK‚ˆ[˜È[™Ó\İ\XØ][ÛŠ
HÂˆİX\™Ø\ÙH˜\YYHİ]K]Û˜\ÚİH\İÛ˜\Úİ[ÙHÈ™]\›ˆBˆ]İ\œ™[›Û\’QÈHÙ]

İÜ™K™]K™›Û\œÈÏÈ×JK›X\È	šYJBˆËÈÜÜÚY\œÈÜ°êpê\È\ˆH[ˆˆİ\™\Üê\È
]\œÈÛÛ™\œØ][ÛœÈ™Y]šY[›™[Ø[œÈÜÜÚY\ŠK‚ˆ›Üˆ›Û\ˆ[ˆİÜ™K™]K™›Û\œÈÏÈ×HÚ\™H\Û˜\Úİ™›Û\œË˜ÛÛZ[œÊÚ\™NˆÈ	šYOH›Û\‹šYJHÂˆÈHİÜ™K™[]Q›Û\Š›Û\‹šY
BˆBˆËÈ™[›Û[XYÙ\È[›[0ê\Ë‚ˆ›ÜˆÛ[ˆÛ˜\Úİ™›Û\œÈÂˆYˆ]İ\œ™[H
İÜ™K™]K™›Û\œÈÏÈ×JK™š\œİ
Ú\™NˆÈ	šYOHÛšYJKİ\œ™[›˜[YHOHÛ›˜[YHÂˆÈHİÜ™Kœ™[˜[YQ›Û\ŠÛšY˜[YNˆÛ›˜[YJBˆBˆBˆËÈ˜]XÚ[Y[È™\İ]\°ê\ÈÛÛ™\œØ][Ûˆ\ˆÛÛ™\œØ][Û‹‚ˆ]İ\œ™[QÈHÙ]
İÜ™K™]K˜ÛÛ™\œØ][ÛœË›X\È	šYJBˆ›ÜˆÛÛ™\œØ][Ûˆ[ˆİÜ™K™]K˜ÛÛ™\œØ][ÛœÈÚ\™Hİ\œ™[QË˜ÛÛZ[œÊÛÛ™\œØ][Û‹šY
HÂˆ]™]š[İ\ÈHÛ˜\Úİ˜ÛÛ™\œØ][Û‘›Û\’QÖØÛÛ™\œØ][Û‹šY]ZYİš[™×HÏHš[ˆ]™]š[İ\ÒQH™]š[İ\Ë™›]X\
URQš[š]
]ZYİš[™ÎŠJBˆYˆÛÛ™\œØ][Û‹™›Û\’QOH™]š[İ\ÒQÂˆÈHİÜ™K›[İ™PÛÛ™\œØ][ÛœÊYÎˆØÛÛ™\œØ][Û‹šYKÎˆ™]š[İ\ÒQ
BˆBˆBˆÛX\”™\\™[Ê
BˆÈHİÜ™Kœ\œÚ\İ

Bˆ\İÖæ6†÷BÒæ–À¢7FFRÒæ–FÆP¢Ğ ¢òòÔ$²¢Ò6–FV6"FRæW7F–ær‡&VçD”B’ÂVâGFVæFçBÆR6†×æF–b7W"6öçfW'6F–öäföÆFW"à ¢&—fFR7FF–2ÆWB&W&VçD¶W’Ò&WFõ6÷'BæföÆFW%&VçG2çc  ¢&—fFRgVæ2W'6—7E&W&VçG2…ÂÆã¢WFõ6÷'EÆâÂ¶W•Fô”C¢µ7G&–æs¢UT”EÒ’°¢f"&VçG3¢µ7G&–æs¢7G&–æsõÒÒ³£¥Ğ¢f÷"7F–öâ–âÆâæ6†V6¶VDföÆFW$7F–öç2°¢–b66Ræ7&VFR†ÆWB¶W’ÂòÂÆWB&VçD¶W’’Ò7F–öâæ¶–æBÂÆWB–BÒ¶W•Fô”E¶¶W•Ò°¢ÆWB&VçD”C¢7G&–æsòÒ&VçD¶W’æfÆDÖ²¶W•Fô”E²CÓòçWV–E7G&–æróòUT”B‡WV–E7G&–æs¢C“òçWV–E7G&–ærĞ¢&VçG5¶–BçWV–E7G&–æuÒÒ&VçD”@¢Ğ¢–b66Rç&W&VçB†ÆWBföÆFW$”BÂÆWB&VçD¶W’’Ò7F–öâæ¶–æB°¢ÆWB&VçD”C¢7G&–æsòÒ&VçD¶W’æfÆDÖ²¶W•Fô”E²CÓòçWV–E7G&–æróòUT”B‡WV–E7G&–æs¢C“òçWV–E7G&–ærĞ¢&VçG5¶föÆFW$”BçWV–E7G&–æuÒÒ&VçD”@¢Ğ¢Ğ¢wV&B&VçG2æ—4V×G’ÂÆWBFFÒG'“ò¥4ôäVæ6öFW"‚’æVæ6öFR‡&VçG2’VÇ6R²&WGW&âĞ¢FVfVÇG2ç6WB†FFÂf÷$¶W“¢6VÆbç&W&VçD¶W’¢Ğ ¢&—fFRgVæ26ÆV%&W&VçG2‚’²FVfVÇG2ç&VÖ÷fTö&¦V7B†f÷$¶W“¢6VÆbç&W&VçD¶W’’Ğ§Ğ