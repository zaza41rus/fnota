import AudioToolbox
import CoreAudio
import Foundation

/// The sound of all other applications, as mono samples. It is never written to disk.
/// macOS asks once for permission; without it every sample is zero.
final class SystemAudio: @unchecked Sendable {
 private let lock = NSLock()
 private var samples:[Float] = []
 private var heardSound = false
 private let control = DispatchQueue(label:"local.fnota.system-audio")
 private let delivery = DispatchQueue(label:"local.fnota.system-audio.samples",qos:.userInitiated)
 // Only the control queue touches the Core Audio objects.
 private var tap = AudioObjectID(kAudioObjectUnknown)
 private var device = AudioObjectID(kAudioObjectUnknown)
 private var proc:AudioDeviceIOProcID?

 deinit { release() }

 /// Anything but silence since the start.
 var heard:Bool { lock.withLock { heardSound } }
 func take()->[Float] {
  lock.withLock {
   let result = samples
   samples.removeAll(keepingCapacity:true)
   return result
  }
 }

 /// Starts again if already running, and returns the sample rate.
 func start() async throws -> Double {
  try await withCheckedThrowingContinuation { continuation in
   control.async { continuation.resume(with:Result { try self.open() }) }
  }
 }
 func stop() { control.async { self.release() } }

 private static func address(_ selector:AudioObjectPropertySelector)->AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
 }
 private static let system = AudioObjectID(kAudioObjectSystemObject)
 static func outputDevice()->AudioObjectID {
  var property = address(kAudioHardwarePropertyDefaultOutputDevice)
  var result = AudioObjectID(kAudioObjectUnknown),size = UInt32(MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(system,&property,0,nil,&size,&result) == noErr else { return AudioObjectID(kAudioObjectUnknown) }
  return result
 }
 private static func ownProcess()->AudioObjectID? {
  var property = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
  var pid = getpid(),result = AudioObjectID(kAudioObjectUnknown),size = UInt32(MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(system,&property,UInt32(MemoryLayout<pid_t>.size),&pid,&size,&result) == noErr,
        result != AudioObjectID(kAudioObjectUnknown) else { return nil }
  return result
 }
 /// Whether another application is playing sound now.
 static func playing()->Bool {
  var property = address(kAudioHardwarePropertyProcessObjectList),size:UInt32 = 0
  guard AudioObjectGetPropertyDataSize(system,&property,0,nil,&size) == noErr,size > 0 else { return false }
  var processes = [AudioObjectID](repeating:0,count:Int(size)/MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(system,&property,0,nil,&size,&processes) == noErr else { return false }
  let own = ownProcess()
  return processes.contains { process in
   guard process != own else { return false }
   var property = address(kAudioProcessPropertyIsRunningOutput),running:UInt32 = 0,size = UInt32(MemoryLayout<UInt32>.size)
   return AudioObjectGetPropertyData(process,&property,0,nil,&size,&running) == noErr && running != 0
  }
 }

 private func open() throws -> Double {
  release()
  let failure = AppFailure.message("Could not capture the sound of this Mac")
  let description = CATapDescription(monoGlobalTapButExcludeProcesses:Self.ownProcess().map { [$0] } ?? [])
  description.name = "fnota"
  description.isPrivate = true
  guard AudioHardwareCreateProcessTap(description,&tap) == noErr else { throw failure }
  do {
   var property = Self.address(kAudioTapPropertyFormat)
   var format = AudioStreamBasicDescription(),size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
   guard AudioObjectGetPropertyData(tap,&property,0,nil,&size,&format) == noErr,format.mSampleRate > 0,
         format.mFormatFlags & kAudioFormatFlagIsFloat != 0,format.mBitsPerChannel == 32 else { throw failure }
   // No real device inside, so a headset microphone can never get into the recording.
   let settings:[String:Any] = [
    kAudioAggregateDeviceNameKey:"fnota",
    kAudioAggregateDeviceUIDKey:UUID().uuidString,
    kAudioAggregateDeviceIsPrivateKey:true,
    kAudioAggregateDeviceTapAutoStartKey:true,
    kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:description.uuid.uuidString,kAudioSubTapDriftCompensationKey:true]]
   ]
   guard AudioHardwareCreateAggregateDevice(settings as CFDictionary,&device) == noErr else { throw failure }
   let limit = Int(format.mSampleRate)*10
   let status = AudioDeviceCreateIOProcIDWithBlock(&proc,device,delivery) { [weak self] _,input,_,_,_ in
    self?.receive(input,limit:limit)
   }
   guard status == noErr,let proc,AudioDeviceStart(device,proc) == noErr else { throw failure }
   return format.mSampleRate
  } catch {
   release()
   throw error
  }
 }
 private func receive(_ input:UnsafePointer<AudioBufferList>,limit:Int) {
  let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating:input))
  guard let buffer = buffers.first,let data = buffer.mData else { return }
  let channels = max(1,Int(buffer.mNumberChannels))
  let values = UnsafeBufferPointer(start:data.assumingMemoryBound(to:Float.self),count:Int(buffer.mDataByteSize)/MemoryLayout<Float>.size)
  lock.withLock {
   for frame in stride(from:0,to:values.count-channels+1,by:channels) {
    var sum:Float = 0
    for channel in 0..<channels { sum += values[frame+channel] }
    if sum != 0 { heardSound = true }
    samples.append(sum/Float(channels))
   }
   // Recognition has fallen behind: the latest words matter more.
   if samples.count > limit { samples.removeFirst(samples.count-limit) }
  }
 }
 private func release() {
  if device != AudioObjectID(kAudioObjectUnknown) {
   if let proc { AudioDeviceStop(device,proc);AudioDeviceDestroyIOProcID(device,proc) }
   AudioHardwareDestroyAggregateDevice(device)
  }
  if tap != AudioObjectID(kAudioObjectUnknown) { AudioHardwareDestroyProcessTap(tap) }
  proc = nil
  device = AudioObjectID(kAudioObjectUnknown)
  tap = AudioObjectID(kAudioObjectUnknown)
 }
}
