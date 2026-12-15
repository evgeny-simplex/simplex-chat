//
//  ShareViewController.swift
//  SimpleX SE
//
//  Created by Levitating Pineapple on 08/07/2024.
//  Copyright © 2024 SimpleX Chat. All rights reserved.
//

import UIKit
import SwiftUI
import SimpleXChat

/// Extension Entry point
/// System will create this controller each time share sheet is invoked
/// using `NSExtensionPrincipalClass` in the info.plist
@objc(ShareViewController)
class ShareViewController: UIHostingController<ShareView> {
    private let model = ShareModel()
    // Assuming iOS continues to only allow single share sheet to be presented at once
    static var isVisible: Bool = false

    @objc init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(rootView: ShareView(model: model))
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        #if MEASURE_ADDRESS_SPACE
        var buffer = [CChar](repeating: 0, count: 4096)
        measure_address_space("extension", &buffer, buffer.count)
        let measured = String(cString: buffer)
        NSLog("SXMEASURE %@", measured)
        let label = UILabel()
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 9)
        label.backgroundColor = .systemBackground
        label.text = measured
        label.accessibilityIdentifier = "sx-measure"
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
        ])
        #else
        ShareModel.CompletionHandler.isEventLoopEnabled = false
        model.setup(context: extensionContext!)
        #endif
    }

    override func viewWillAppear(_ animated: Bool) {
        logger.debug("ShareSheet will appear")
        super.viewWillAppear(animated)
        Self.isVisible = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        logger.debug("ShareSheet will dissappear")
        super.viewWillDisappear(animated)
        ShareModel.CompletionHandler.isEventLoopEnabled = false
        Self.isVisible = false
    }
}
