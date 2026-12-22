import SwiftUI

/// Картинка каталога через защищённый загрузчик (RemoteImageCache, как у
/// новостей): при смене товара прежняя картинка не показывается.
struct MarketRemoteImage: View {
    let urlString: String
    let title: String
    var contentMode: ContentMode = .fit
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.clear
            }
        }
        .accessibilityLabel(title)
        .task(id: urlString) {
            image = nil
            let loaded = await RemoteImageCache.load(urlString)
            // Смена товара отменяет задачу: старый ответ не должен
            // перезаписать картинку нового.
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// Экран «Другие доступные тарифы»: подборки каталога VK-маркета.
struct MarketAlbumsView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.state.marketAlbumsBusy && model.state.marketAlbums.isEmpty {
                    Text("Загружаем каталог…")
                    ProgressView()
                }
                if let message = model.state.marketAlbumsMessage {
                    Text(message).foregroundStyle(VidikonPalette.error)
                    Button("Повторить") { model.openMarketAlbums() }
                        .buttonStyle(.bordered)
                }
                // Кнопки-картинки друг за другом, как на странице VK-маркета:
                // названия уже нарисованы на обложках — подпись не нужна.
                ForEach(model.state.marketAlbums, id: \.id) { album in
                    Button { model.openMarketAlbum(album) } label: {
                        MarketRemoteImage(
                            urlString: album.coverURL ?? "",
                            title: album.title,
                            contentMode: .fit
                        )
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1.93, contentMode: .fit)
                        .background(VidikonPalette.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Список тарифов выбранной подборки: фото, название, цена.
struct MarketProductsView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if model.state.marketProductsBusy && model.state.marketProducts.isEmpty {
                    Text("Загружаем тарифы…")
                    ProgressView()
                }
                if let message = model.state.marketProductsMessage {
                    Text(message).foregroundStyle(VidikonPalette.error)
                    Button("Повторить") { model.retryMarketProducts() }
                        .buttonStyle(.bordered)
                }
                ForEach(model.state.marketProducts, id: \.id) { product in
                    Button { model.openMarketProduct(product) } label: {
                        HStack(spacing: 12) {
                            MarketRemoteImage(
                                urlString: product.imageURL ?? "",
                                title: product.title,
                                contentMode: .fill
                            )
                            .frame(width: 84, height: 100)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(product.title)
                                    .font(.headline)
                                if let price = product.price?.nilIfBlank {
                                    Text(price)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(VidikonPalette.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Карточка товара: большая картинка, цена и полное описание.
struct MarketProductView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        ScrollView {
            if let product = model.state.marketProduct {
                VStack(alignment: .leading, spacing: 12) {
                    if let url = product.imageURL?.nilIfBlank {
                        MarketRemoteImage(urlString: url, title: product.title, contentMode: .fit)
                            .frame(maxWidth: .infinity, minHeight: 200)
                    }
                    Text(product.title)
                        .font(.title3.weight(.semibold))
                    if let price = product.price?.nilIfBlank {
                        Text(price)
                            .font(.headline)
                    }
                    if let description = product.description?.nilIfBlank {
                        // Text сохраняет переносы строк описания с VK.
                        Text(description)
                    }
                }
            }
        }
    }
}
