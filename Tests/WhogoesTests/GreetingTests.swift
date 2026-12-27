import Testing

@testable import Whogoes

@Test func greetsByName() {
  #expect(greet("world") == "hello, world")
}
