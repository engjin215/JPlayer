import XCTest
@testable import XPTVPlayer

final class XPTVRuntimeTests: XCTestCase {
    func testCheerioAndCryptoJSAndHelpers() async throws {
        let script = """
        const cheerio = createCheerio();
        const CryptoJS = createCryptoJS();

        async function getConfig() {
          const hash = CryptoJS.MD5('xptv').toString();
          return jsonify({
            ver: 1,
            title: 'Test-' + hash.slice(0, 6),
            site: 'https://example.com',
            tabs: [{ name: '电影', ext: { id: 1 } }]
          });
        }

        async function getCards(ext) {
          ext = argsify(ext);
          const $ = cheerio.load('<div class="item"><a href="/v/1" title="测试电影"><span>HD</span></a></div>');
          const list = [];
          $('.item a').each((_, el) => {
            list.push({
              vod_id: $(el).attr('href'),
              vod_name: $(el).attr('title'),
              vod_pic: 'https://example.com/p.jpg',
              vod_remarks: $(el).find('span').text(),
              ext: { url: 'https://example.com' + $(el).attr('href'), page: ext.page }
            });
          });
          return jsonify({ list: list, filter: [] });
        }

        async function getTracks(ext) {
          return jsonify({
            list: [{
              title: '默认',
              tracks: [{ name: '第1集', pan: '', ext: { url: 'https://example.com/play/1' } }]
            }]
          });
        }

        async function getPlayinfo(ext) {
          const decoded = atob(btoa('https://example.com/video.m3u8'));
          return jsonify({
            urls: [decoded],
            headers: [{ 'Referer': 'https://example.com/' }]
          });
        }

        async function search(ext) {
          ext = argsify(ext);
          return jsonify({
            list: [{
              vod_id: 's1',
              vod_name: '搜索结果: ' + ext.text,
              vod_pic: '',
              vod_remarks: '1080P',
              ext: { url: 'https://example.com/v/s1' }
            }]
          });
        }
        """

        let runtime = try XPTVJSRuntime(scriptSource: script, bundle: Bundle(for: XPTVRuntimeTests.self))

        let config = try await runtime.getConfig()
        XCTAssertTrue(config.title?.hasPrefix("Test-") == true)
        XCTAssertEqual(config.tabs.count, 1)
        XCTAssertEqual(config.tabs.first?.name, "电影")

        let cards = try await runtime.getCards(ext: ["id": .int(1), "page": .int(2)])
        XCTAssertEqual(cards.list.count, 1)
        XCTAssertEqual(cards.list.first?.vodName, "测试电影")
        XCTAssertEqual(cards.list.first?.vodRemarks, "HD")

        let tracks = try await runtime.getTracks(ext: cards.list.first?.ext)
        XCTAssertEqual(tracks.list.first?.tracks.count, 1)
        XCTAssertEqual(tracks.list.first?.tracks.first?.name, "第1集")

        let playInfo = try await runtime.getPlayinfo(ext: tracks.list.first?.tracks.first?.ext)
        XCTAssertEqual(playInfo.urls, ["https://example.com/video.m3u8"])
        XCTAssertEqual(playInfo.headers(for: 0)["Referer"], "https://example.com/")

        let searchRes = try await runtime.search(text: "流浪地球", page: 1)
        XCTAssertEqual(searchRes.list.first?.vodName, "搜索结果: 流浪地球")
    }

    func testMacCMSPlayGroupParsingAndDefaultSitesDecoding() throws {
        let groups = MacCMSClient.parsePlayGroups(
            from: "hym3u8$$$备用",
            urls: "第1集$https://a.com/1.m3u8#第2集$https://a.com/2.m3u8$$$HD$https://b.com/1.mp4"
        )
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].title, "hym3u8")
        XCTAssertEqual(groups[0].tracks.count, 2)
        XCTAssertEqual(groups[0].tracks[1].name, "第2集")
        XCTAssertEqual(groups[0].tracks[1].ext?.objectValue["url"]?.stringValue, "https://a.com/2.m3u8")
        XCTAssertEqual(groups[1].title, "备用")
        XCTAssertEqual(groups[1].tracks[0].ext?.objectValue["url"]?.stringValue, "https://b.com/1.mp4")

        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "default_sites", withExtension: "json")
                ?? Bundle(for: XPTVRuntimeTests.self).url(forResource: "default_sites", withExtension: "json")
        )
        let data = try Data(contentsOf: url)
        let doc = try JSONDecoder().decode(SitesDocument.self, from: data)
        XCTAssertEqual(doc.sites.count, 128)
    }

    func testKanju82RuntimeEndToEnd() async throws {
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "kanju82", withExtension: "js")
                ?? Bundle(for: XPTVRuntimeTests.self).url(forResource: "kanju82", withExtension: "js")
        )
        let source = try String(contentsOf: url, encoding: .utf8)
        let runtime = try XPTVJSRuntime(scriptSource: source)
        let searchRes = try await runtime.search(text: "云初令", page: 1)
        XCTAssertFalse(searchRes.list.isEmpty, "kanju82 search should return 云初令")
        let card = searchRes.list[0]
        let tracksRes = try await runtime.getTracks(ext: card.ext)
        XCTAssertFalse(tracksRes.list.first?.tracks.isEmpty ?? true, "kanju82 getTracks should return episodes")
        let firstTrack = try XCTUnwrap(tracksRes.list.first?.tracks.first)
        let playInfo = try await runtime.getPlayinfo(ext: firstTrack.ext)
        XCTAssertFalse(playInfo.urls.isEmpty, "kanju82 getPlayinfo should return playable URLs")
        print("KANJU82_PLAY_URL:", playInfo.urls.first ?? "")
    }

    func testGistSyncMergeKeepsNewestHistoryAndUnionsFavoritesAndSearch() {
        let site = SiteItem(name: "TestSite", type: 3, api: "csp_test", ext: "https://example.com/a.js")
        let cardA = VodCard(vodId: "a", vodName: "Movie A", vodPic: "")
        let cardB = VodCard(vodId: "b", vodName: "Movie B", vodPic: "")

        let t1 = Date(timeIntervalSince1970: 1000)
        let t2 = Date(timeIntervalSince1970: 2000)

        let local = JPlayerSyncPayload(
            updatedAt: t1,
            history: [
                WatchHistoryItem(site: site, card: cardA, lastEpisodeName: "Ep1", lastGroupIndex: 0, lastTrackIndex: 0, positionSeconds: 120, durationSeconds: 1000, updatedAt: t1)
            ],
            favorites: [FavoriteItem(site: site, card: cardA, addedAt: t1)],
            searchHistory: ["蜘蛛侠", "沙丘"]
        )

        let remote = JPlayerSyncPayload(
            updatedAt: t2,
            history: [
                WatchHistoryItem(site: site, card: cardA, lastEpisodeName: "Ep2", lastGroupIndex: 0, lastTrackIndex: 1, positionSeconds: 300, durationSeconds: 1000, updatedAt: t2),
                WatchHistoryItem(site: site, card: cardB, lastEpisodeName: "Ep1", lastGroupIndex: 0, lastTrackIndex: 0, positionSeconds: 60, durationSeconds: 900, updatedAt: t1)
            ],
            favorites: [FavoriteItem(site: site, card: cardB, addedAt: t2)],
            searchHistory: ["沙丘", "流浪地球"]
        )

        let merged = GistSyncService.merge(local: local, remote: remote)
        XCTAssertEqual(merged.history.count, 2)
        XCTAssertEqual(merged.history.first?.card.vodName, "Movie A")
        XCTAssertEqual(merged.history.first?.lastEpisodeName, "Ep2")
        XCTAssertEqual(merged.history.first?.positionSeconds, 300)
        XCTAssertEqual(merged.favorites.count, 2)
        XCTAssertEqual(merged.searchHistory, ["蜘蛛侠", "沙丘", "流浪地球"])
    }

    func testGistSyncMergeSitesAndDeletedTrash() {
        let s1 = SiteItem(name: "Site1", type: 3, api: "csp_1", ext: "https://a.com/1.js")
        let s2 = SiteItem(name: "Site2", type: 3, api: "csp_2", ext: "https://a.com/2.js")
        let s3 = SiteItem(name: "Site3", type: 3, api: "csp_3", ext: "https://a.com/3.js")

        let tOld = Date(timeIntervalSince1970: 1000)
        let tNew = Date(timeIntervalSince1970: 2000)

        let local = JPlayerSyncPayload(
            updatedAt: tOld,
            history: [],
            favorites: [],
            searchHistory: [],
            sites: [s1, s2],
            deletedSites: []
        )
        let remote = JPlayerSyncPayload(
            updatedAt: tNew,
            history: [],
            favorites: [],
            searchHistory: [],
            sites: [s1, s3],
            deletedSites: [s2]
        )

        let merged = GistSyncService.merge(local: local, remote: remote)
        XCTAssertEqual(merged.sites?.map(\.name), ["Site1", "Site3"])
        XCTAssertEqual(merged.deletedSites?.map(\.name), ["Site2"])
    }
}
