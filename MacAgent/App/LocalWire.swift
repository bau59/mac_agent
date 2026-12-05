import Foundation
import Darwin

enum LocalWire {
    static let maxRequest=2_000_000
    static let maxResponse=16_777_216
    static func directory() throws -> URL {
        try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("MacAgent/api",isDirectory:true)
    }
    static func address(_ path:String) throws -> sockaddr_un {
        var addr=sockaddr_un()
        let bytes=Array(path.utf8)+[0]
        guard bytes.count<=MemoryLayout.size(ofValue:addr.sun_path) else {
            throw AgentError.message("Слишком длинный путь Unix-сокета.")
        }
        addr.sun_family=sa_family_t(AF_UNIX)
        addr.sun_len=UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&addr.sun_path) { $0.copyBytes(from:bytes) }
        return addr
    }
    static func socketFD() throws -> Int32 {
        let fd=Darwin.socket(AF_UNIX,SOCK_STREAM,0)
        guard fd>=0 else {throw AgentError.message("Не удалось создать Unix-сокет.")}
        return fd
    }
    static func configure(_ fd:Int32) {
        var one:Int32=1
        var timeout=timeval(tv_sec:10,tv_usec:0)
        _=setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,socklen_t(MemoryLayout<Int32>.size))
        _=setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
        _=setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
    }
    static func connect(_ path:String) throws -> Int32 {
        var addr=try address(path)
        let fd=try socketFD()
        configure(fd)
        let result=withUnsafePointer(to:&addr){ptr in
            ptr.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size))}
        }
        guard result==0 else {Darwin.close(fd);throw AgentError.message("Локальный API недоступен. Включите его в MacAgent.")}
        return fd
    }
    static func readLine(_ fd:Int32,limit:Int) throws -> Data {
        var data=Data(),buffer=[UInt8](repeating:0,count:8192)
        while data.count<=limit {
            let count=buffer.withUnsafeMutableBytes{Darwin.read(fd,$0.baseAddress, $0.count)}
            if count<0 && errno==EINTR {continue}
            guard count>0 else {throw AgentError.message("Соединение закрыто или истёк тайм-аут.")}
            if let end=buffer.prefix(count).firstIndex(of:10) {
                guard data.count+end<=limit,end==count-1 else {throw AgentError.message("Неверный размер/формат сообщения.")}
                data.append(contentsOf:buffer.prefix(end));return data
            }
            data.append(contentsOf:buffer.prefix(count))
        }
        throw AgentError.message("Сообщение слишком большое.")
    }
    static func writeLine(_ fd:Int32,_ data:Data) throws {
        var bytes=data;bytes.append(10)
        try bytes.withUnsafeBytes { raw in
            var offset=0
            while offset<raw.count {
                let n=Darwin.write(fd,raw.baseAddress!.advanced(by:offset),raw.count-offset)
                if n<0 && errno==EINTR {continue}
                guard n>0 else {throw AgentError.message("Не удалось отправить ответ.")}
                offset+=n
            }
        }
    }
    static func encode(_ value:Any) throws -> Data {
        try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys])
    }
    static func decode(_ data:Data) throws -> [String:Any] {
        guard let value=try JSONSerialization.jsonObject(with:data) as? [String:Any] else {throw AgentError.message("Ожидается JSON-объект.")}
        return value
    }
}
