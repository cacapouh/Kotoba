import Foundation
import CoreML
import HaasCoreML
@main struct Speed {
 static func main() async throws {
   let url = URL(fileURLWithPath: "/Applications/Kotoba.app/Contents/Resources/Model")
   let audio = try loadAudio(url:URL(fileURLWithPath:CommandLine.arguments[1]))
   let model = try await HaasTranscriber.load(directory:url,computeUnits:.cpuOnly)
   print("duration",Double(audio.count)/16000)
   try await model.prepare(windows:[512])
   for _ in 0..<2 {
     let start = ContinuousClock.now
     let text = try await model.transcribe(audio,mode:"verbatim")
     print("offline",start.duration(to:.now),text)
     fflush(stdout)
   }
   model.releaseEncoder()
   try await model.prepare(streaming:true)
   let stream = try model.makeStreamSession(mode:"verbatim")
   try stream.push(audio)
   let start = ContinuousClock.now
   var count = 0
   while try await stream.step(final:true) {
      count += 1
      if count % 5 == 0 { print("step",count,start.duration(to:.now)); fflush(stdout) }
   }
   print("stream",start.duration(to:.now),count,stream.text,stream.timings)
 }
}
