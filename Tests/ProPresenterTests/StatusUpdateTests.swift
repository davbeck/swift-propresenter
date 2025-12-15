import Foundation
import Testing

@testable import ProPresenter

struct StatusUpdateTests {
	@Test func decode() async throws {
		let json = """
		  {
			"url": "presentation/current",
			"data": {
			  "presentation": {
				"id": {
				  "uuid": "21125CB3-0149-4845-BB81-B7C1B8270DD8",
				  "name": "Countdown",
				  "index": 4294967295
				},
				"groups": [
				  {
					"name": "Group",
					"color": {
					  "red": 0.3333333432674408,
					  "green": 0.3333333432674408,
					  "blue": 0.3333333432674408,
					  "alpha": 1.0
					},
					"slides": [
					  {
						"enabled": true,
						"notes": "",
						"text": "754:56",
						"label": "Pre-Service 5:00",
						"size": {
						  "width": 1920,
						  "height": 1080
						}
					  }
					],
					"uuid": "6FE0F31C-BA52-43E9-B7D0-ADF3A5B01BA5"
				  }
				],
				"has_timeline": false,
				"presentation_path": "/Users/davbeck/Library/Application Support/RenewedVision/ProPresenter/UserWorkspaces/ProPresenter/Libraries/Sample 1/Countdown.pro",
				"destination": "presentation",
				"arrangements": [
				  {
					"id": {
					  "uuid": "62A66C74-8E0A-41AD-969E-CA72E94D7B7A",
					  "name": "11-20-16",
					  "index": 0
					},
					"groups": [

					]
				  }
				],
				"current_arrangement": "",
				"field_type": "standard",
				"is_authorized": true
			  }
			}
		  }
		"""

		let data = Data(json.utf8)

		let update = try JSONDecoder().decode(Update.self, from: data)

		#expect(
			update == .presentationCurrent(
				.init(
					presentation: .init(
						id: .init(
							name: "Countdown",
							index: 4_294_967_295,
							uuid: UUID(uuidString: "21125CB3-0149-4845-BB81-B7C1B8270DD8")!
						)
//						groups: [
//							.init(
//								name: "Group",
//								color: .init(
//									red: 0.3333333432674408,
//									green: 0.3333333432674408,
//									blue: 0.3333333432674408,
//									alpha: 1.0
//								),
//								slides: [
//									.init(
//										enabled: true,
//										notes: "",
//										text: "754:56",
//										label: "Pre-Service 5:00",
//										size: .init(width: 1920, height: 1080)
//									),
//								],
//								uuid: UUID(uuidString: "6FE0F31C-BA52-43E9-B7D0-ADF3A5B01BA5")!
//							),
//						],
//						hasTimeline: false,
//						presentationPath: "/Users/davbeck/Library/Application Support/RenewedVision/ProPresenter/UserWorkspaces/ProPresenter/Libraries/Sample 1/Countdown.pro",
//						destination: .presentation,
//						currentArrangement: "",
//						fieldType: "standard",
//						isAuthorized: true
					)
				)
			)
		)
	}
}
