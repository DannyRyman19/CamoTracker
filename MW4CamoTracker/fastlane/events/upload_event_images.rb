require "spaceship"; require "json"; require "net/http"; require "digest"; require "uri"
Spaceship::ConnectAPI.token = Spaceship::ConnectAPI::Token.create(key_id: ENV["ASC_KEY_ID"], issuer_id: ENV["ASC_ISSUER_ID"], key: File.read(File.expand_path("~/VinewoodVault/AuthKey_5RC4WZYFW9.p8")))
c = Spaceship::ConnectAPI.client.tunes_request_client
dir = ARGV[0]; by = JSON.parse(File.read("#{dir}/loc_ids.json"))
files = { "EVENT_CARD" => "#{dir}/card_1920x1080.png", "EVENT_DETAILS_PAGE" => "#{dir}/details_1080x1920.png" }
by.each do |loc, lid|
  files.each do |type, path|
    bytes = File.binread(path)
    begin
      r = c.post("v1/appEventScreenshots", { data: { type: "appEventScreenshots", attributes: { fileSize: bytes.bytesize, fileName: File.basename(path), appEventAssetType: type },
        relationships: { appEventLocalization: { data: { type: "appEventLocalizations", id: lid } } } } }).body["data"]
      r["attributes"]["uploadOperations"].each do |op|
        uri = URI(op["url"]); req = Net::HTTP::Put.new(uri)
        op["requestHeaders"].each { |h| req[h["name"]] = h["value"] }
        req.body = bytes[op["offset"], op["length"]]
        res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
        raise "upload #{res.code}" unless res.code.to_i < 300
      end
      c.patch("v1/appEventScreenshots/#{r["id"]}", { data: { type: "appEventScreenshots", id: r["id"], attributes: { uploaded: true } } })
      puts "#{loc} #{type} ok"
    rescue => e
      puts "#{loc} #{type} FAILED #{e.message[0, 200]}"
    end
  end
end
