@main
enum Check {
 @MainActor static func main() async {
   let sequence = CaptureSequence()
   let (feed, channel) = AsyncStream<Int>.makeStream()
   let (hold, release) = AsyncStream<Int>.makeStream()
   var order = [String]()
   let task=Task {
     await sequence.run {
       order.append("live")
       for await _ in feed {}
       await sequence.finishCapture()
       order.append("stopped")
     }
   }
   while order.isEmpty {await Task.yield()}
   sequence.capture {
      order.append("capturing")
      for await _ in hold {}
      order.append("saved")
   }
   sequence.capture {order.append("duplicate")}
   task.cancel()
   let restart=Task {await sequence.run {order.append("resumed")}}
   while order.count<2 {await Task.yield()}
   for _ in 0...10 {await Task.yield()}
   precondition(order==["live","capturing"])
   release.finish()
   await task.value
   await restart.value
   channel.finish()
   precondition(order==["live","capturing","saved","stopped","resumed"])
   print(order)
 }
}
