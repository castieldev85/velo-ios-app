//
//  ChatPlaceholder.swift
//  Monal
//
//  Created by Thilo Molitor on 30.11.22.
//  Copyright © 2022 monal-im.org. All rights reserved.
//

struct ChatPlaceholder: View {
    @Environment(\.colorScheme) var colorScheme
    var body: some View {
        ZStack {
            if colorScheme == .dark {
                Color.black
            } else {
                Color.white
            }
            //VELO: logo Velo al centro al posto del parco disegnato di Monal
            Image(colorScheme == .dark ? .parkWhiteBlack : .parkColors)
                .resizable()
                .scaledToFit()
                .frame(width: 120, height: 120)
        }
    }
}

struct ChatPlaceholder_Previews: PreviewProvider {
    static var previews: some View {
        ChatPlaceholder()
    }
}
