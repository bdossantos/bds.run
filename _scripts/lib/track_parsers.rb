# frozen_string_literal: true

require 'time'
require 'zlib'
require 'stringio'

begin
  require 'nokogiri'
  HAS_NOKOGIRI = true
rescue LoadError
  require 'rexml/document'
  HAS_NOKOGIRI = false
end

module RaceTracks
  TrackPoint = Struct.new(:lat, :lon, :ele, :time, :hr, :dist_m, keyword_init: true)
  ParsedTrack = Struct.new(:segments, :start_time, :format, keyword_init: true)

  # Unified parser entrypoint supporting .gpx, .tcx, .fit and their .gz variants.
  module TrackParsers
    module_function

    def parse_file(path)
      raw = read_bytes(path)
      fmt = detect_format(path, raw)

      case fmt
      when :gpx then GpxParser.parse(raw)
      when :tcx then TcxParser.parse(raw)
      when :fit then FitParser.parse(raw)
      else
        raise ArgumentError, "Unsupported track format for #{path}"
      end
    end

    def read_bytes(path)
      data = File.binread(path)
      return data unless path.downcase.end_with?('.gz') || gzip_magic?(data)

      Zlib::GzipReader.new(StringIO.new(data)).read
    end

    def gzip_magic?(bytes)
      bytes.bytesize >= 2 && bytes.getbyte(0) == 0x1f && bytes.getbyte(1) == 0x8b
    end

    def detect_format(path, raw)
      lower = path.downcase.sub(/\.gz\z/, '')
      return :gpx if lower.end_with?('.gpx')
      return :tcx if lower.end_with?('.tcx')
      return :fit if lower.end_with?('.fit')

      return :fit if raw.bytesize >= 12 && raw.byteslice(8, 4) == '.FIT'

      head = raw.byteslice(0, 512).to_s.downcase
      return :gpx if head.include?('<gpx')
      return :tcx if head.include?('<trainingcenterdatabase')

      nil
    end
  end

  # Parses GPX 1.0 / 1.1 tracks (Suunto, Sports Tracker, Strava, RunGap, Garmin).
  module GpxParser
    module_function

    def parse(xml_bytes)
      segments = HAS_NOKOGIRI ? parse_nokogiri(xml_bytes) : parse_rexml(xml_bytes)
      segments.reject!(&:empty?)
      first_time = segments.flatten.map(&:time).compact.first
      ParsedTrack.new(segments: segments, start_time: first_time, format: :gpx)
    end

    def parse_nokogiri(xml_bytes)
      doc = Nokogiri::XML(xml_bytes)
      doc.remove_namespaces!

      trksegs = doc.xpath('//trkseg')
      if trksegs.empty?
        # Fallback for route-only GPX files (<rte><rtept>)
        pts = doc.xpath('//rtept').map { |node| extract_nokogiri_point(node) }.compact
        return pts.empty? ? [] : [pts]
      end

      trksegs.map do |seg|
        seg.xpath('./trkpt').map { |node| extract_nokogiri_point(node) }.compact
      end
    end

    def extract_nokogiri_point(node)
      lat = parse_float(node['lat'])
      lon = parse_float(node['lon'])
      return nil unless valid_lat_lon?(lat, lon)

      ele = parse_float(node.at_xpath('./ele')&.text)
      time = parse_time(node.at_xpath('./time')&.text)
      hr_node = node.at_xpath('.//hr') || node.at_xpath('.//heartrate')
      hr = parse_hr(hr_node&.text)

      TrackPoint.new(lat: lat, lon: lon, ele: ele, time: time, hr: hr)
    end

    def parse_rexml(xml_bytes)
      doc = REXML::Document.new(xml_bytes.force_encoding('UTF-8'))
      segments = []

      doc.elements.each('//trkseg') do |seg|
        pts = []
        seg.elements.each('trkpt') do |pt|
          point = extract_rexml_point(pt)
          pts << point if point
        end
        segments << pts unless pts.empty?
      end

      if segments.empty?
        pts = []
        doc.elements.each('//rtept') do |pt|
          point = extract_rexml_point(pt)
          pts << point if point
        end
        segments << pts unless pts.empty?
      end

      segments
    end

    def extract_rexml_point(pt)
      lat = parse_float(pt.attributes['lat'])
      lon = parse_float(pt.attributes['lon'])
      return nil unless valid_lat_lon?(lat, lon)

      ele = parse_float(pt.elements['ele']&.text)
      time = parse_time(pt.elements['time']&.text)
      hr_text = nil
      pt.elements.each('.//*') do |el|
        if el.name.downcase == 'hr' || el.name.downcase == 'heartrate'
          hr_text = el.text
          break
        end
      end

      TrackPoint.new(lat: lat, lon: lon, ele: ele, time: time, hr: parse_hr(hr_text))
    end

    def parse_float(val)
      return nil if val.nil?

      str = val.to_s.strip
      return nil if str.empty?

      f = Float(str)
      f.finite? ? f : nil
    rescue ArgumentError
      nil
    end

    def parse_hr(val)
      f = parse_float(val)
      return nil if f.nil?

      bpm = f.round
      bpm >= 30 && bpm <= 240 ? bpm : nil
    end

    def parse_time(val)
      return nil if val.nil? || val.to_s.strip.empty?

      Time.iso8601(val.to_s.strip).utc
    rescue ArgumentError
      Time.parse(val.to_s.strip).utc
    rescue ArgumentError
      nil
    end

    def valid_lat_lon?(lat, lon)
      return false if lat.nil? || lon.nil?

      lat.between?(-90.0, 90.0) && lon.between?(-180.0, 180.0) && !(lat.zero? && lon.zero?)
    end
  end

  # Parses Garmin TCX XML files.
  module TcxParser
    module_function

    def parse(xml_bytes)
      segments = HAS_NOKOGIRI ? parse_nokogiri(xml_bytes) : parse_rexml(xml_bytes)
      segments.reject!(&:empty?)
      first_time = segments.flatten.map(&:time).compact.first
      ParsedTrack.new(segments: segments, start_time: first_time, format: :tcx)
    end

    def parse_nokogiri(xml_bytes)
      doc = Nokogiri::XML(xml_bytes)
      doc.remove_namespaces!

      doc.xpath('//Track').map do |track|
        track.xpath('./Trackpoint').map do |tp|
          lat = GpxParser.parse_float(tp.at_xpath('./Position/LatitudeDegrees')&.text)
          lon = GpxParser.parse_float(tp.at_xpath('./Position/LongitudeDegrees')&.text)
          next nil unless GpxParser.valid_lat_lon?(lat, lon)

          ele = GpxParser.parse_float(tp.at_xpath('./AltitudeMeters')&.text)
          time = GpxParser.parse_time(tp.at_xpath('./Time')&.text)
          hr = GpxParser.parse_hr(tp.at_xpath('./HeartRateBpm/Value')&.text)
          dist = GpxParser.parse_float(tp.at_xpath('./DistanceMeters')&.text)

          TrackPoint.new(lat: lat, lon: lon, ele: ele, time: time, hr: hr, dist_m: dist)
        end.compact
      end
    end

    def parse_rexml(xml_bytes)
      doc = REXML::Document.new(xml_bytes.force_encoding('UTF-8'))
      segments = []

      doc.elements.each('//Track') do |track|
        pts = []
        track.elements.each('Trackpoint') do |tp|
          pos = tp.elements['Position']
          next unless pos

          lat = GpxParser.parse_float(pos.elements['LatitudeDegrees']&.text)
          lon = GpxParser.parse_float(pos.elements['LongitudeDegrees']&.text)
          next unless GpxParser.valid_lat_lon?(lat, lon)

          ele = GpxParser.parse_float(tp.elements['AltitudeMeters']&.text)
          time = GpxParser.parse_time(tp.elements['Time']&.text)
          hr = GpxParser.parse_hr(tp.elements['HeartRateBpm/Value']&.text)
          dist = GpxParser.parse_float(tp.elements['DistanceMeters']&.text)

          pts << TrackPoint.new(lat: lat, lon: lon, ele: ele, time: time, hr: hr, dist_m: dist)
        end
        segments << pts unless pts.empty?
      end

      segments
    end
  end

  # Pure-Ruby binary FIT protocol parser for GPS record messages.
  # Supports chained FIT files, little/big-endian architectures, developer data fields,
  # compressed timestamp headers, and enhanced_altitude.
  module FitParser
    FIT_EPOCH_OFFSET = 631_065_600 # Seconds between 1970-01-01 and 1989-12-31 UTC
    SEMICIRCLES_TO_DEG = 180.0 / 2_147_483_648.0
    RECORD_GLOBAL_MSG = 20

    BASE_TYPES = {
      0x00 => { size: 1, le: 'C',  be: 'C',  invalid: 0xFF },
      0x01 => { size: 1, le: 'c',  be: 'c',  invalid: 0x7F },
      0x02 => { size: 1, le: 'C',  be: 'C',  invalid: 0xFF },
      0x83 => { size: 2, le: 's<', be: 's>', invalid: 0x7FFF },
      0x84 => { size: 2, le: 'S<', be: 'S>', invalid: 0xFFFF },
      0x85 => { size: 4, le: 'l<', be: 'l>', invalid: 0x7FFFFFFF },
      0x86 => { size: 4, le: 'L<', be: 'L>', invalid: 0xFFFFFFFF },
      0x88 => { size: 4, le: 'e',  be: 'g',  invalid: nil },
      0x89 => { size: 8, le: 'E',  be: 'G',  invalid: nil },
      0x0A => { size: 1, le: 'C',  be: 'C',  invalid: 0x00 },
      0x8B => { size: 2, le: 'S<', be: 'S>', invalid: 0x0000 },
      0x8C => { size: 4, le: 'L<', be: 'L>', invalid: 0x00000000 }
    }.freeze

    FieldDef = Struct.new(:num, :size, :base_type, keyword_init: true)
    MsgDef = Struct.new(:global_num, :arch, :fields, :dev_bytes, keyword_init: true)

    module_function

    def parse(bytes)
      bytes = bytes.b
      points = []
      offset = 0

      while offset + 12 <= bytes.bytesize
        header_size = bytes.getbyte(offset)
        break if header_size < 12 || offset + header_size > bytes.bytesize
        break unless bytes.byteslice(offset + 8, 4) == '.FIT'

        data_size = bytes.byteslice(offset + 4, 4).unpack1('L<')
        data_start = offset + header_size
        data_end = [data_start + data_size, bytes.bytesize].min

        parse_data_section(bytes, data_start, data_end, points)

        # Advance past data section and trailing 2-byte CRC for chained FIT files
        offset = data_end + 2
      end

      segments = points.empty? ? [] : [points]
      first_time = points.map(&:time).compact.first
      ParsedTrack.new(segments: segments, start_time: first_time, format: :fit)
    end

    def parse_data_section(bytes, pos, data_end, points)
      defs = {}
      last_timestamp = nil

      while pos < data_end
        header = bytes.getbyte(pos)
        pos += 1

        if (header & 0x80) != 0
          # Compressed timestamp data message
          local_type = (header >> 5) & 0x03
          time_offset = header & 0x1F
          msg_def = defs[local_type]
          break unless msg_def

          if last_timestamp
            delta = (time_offset - (last_timestamp & 0x1F)) & 0x1F
            last_timestamp += delta
          end

          pos, last_timestamp = read_data_message(bytes, pos, data_end, msg_def, points, last_timestamp, compressed_ts: true)
        elsif (header & 0x40) != 0
          # Definition message
          local_type = header & 0x0F
          has_dev = (header & 0x20) != 0
          break if pos + 5 > data_end

          arch = bytes.getbyte(pos + 1)
          global_num = bytes.byteslice(pos + 2, 2).unpack1(arch == 1 ? 'S>' : 'S<')
          num_fields = bytes.getbyte(pos + 4)
          pos += 5

          break if pos + (num_fields * 3) > data_end

          fields = []
          num_fields.times do
            f_num = bytes.getbyte(pos)
            f_size = bytes.getbyte(pos + 1)
            f_type = bytes.getbyte(pos + 2)
            pos += 3
            fields << FieldDef.new(num: f_num, size: f_size, base_type: f_type)
          end

          dev_bytes = 0
          if has_dev
            break if pos >= data_end

            num_dev = bytes.getbyte(pos)
            pos += 1
            break if pos + (num_dev * 3) > data_end

            num_dev.times do
              dev_bytes += bytes.getbyte(pos + 1)
              pos += 3
            end
          end

          defs[local_type] = MsgDef.new(global_num: global_num, arch: arch, fields: fields, dev_bytes: dev_bytes)
        else
          # Normal data message
          local_type = header & 0x0F
          msg_def = defs[local_type]
          break unless msg_def

          pos, last_timestamp = read_data_message(bytes, pos, data_end, msg_def, points, last_timestamp, compressed_ts: false)
        end
      end
    end

    def read_data_message(bytes, pos, data_end, msg_def, points, last_timestamp, compressed_ts:)
      is_record = (msg_def.global_num == RECORD_GLOBAL_MSG)
      lat_raw = nil
      lon_raw = nil
      alt_raw = nil
      enh_alt_raw = nil
      hr_raw = nil
      dist_raw = nil
      ts_raw = nil

      msg_def.fields.each do |field|
        return [data_end, last_timestamp] if pos + field.size > data_end

        if is_record || field.num == 253
          val = decode_scalar(bytes, pos, field, msg_def.arch)
          if field.num == 253 && val
            ts_raw = val
          elsif is_record && val
            case field.num
            when 0 then lat_raw = val
            when 1 then lon_raw = val
            when 2 then alt_raw = val
            when 3 then hr_raw = val
            when 5 then dist_raw = val
            when 78 then enh_alt_raw = val
            end
          end
        end

        pos += field.size
      end

      pos += msg_def.dev_bytes
      return [data_end, last_timestamp] if pos > data_end

      if ts_raw
        last_timestamp = ts_raw
      elsif !compressed_ts
        ts_raw = last_timestamp
      end

      if is_record && lat_raw && lon_raw
        lat = lat_raw * SEMICIRCLES_TO_DEG
        lon = lon_raw * SEMICIRCLES_TO_DEG
        if GpxParser.valid_lat_lon?(lat, lon)
          ele_val = enh_alt_raw || alt_raw
          ele = ele_val ? (ele_val / 5.0) - 500.0 : nil
          ele = nil if ele && (ele < -500.0 || ele > 9000.0)
          ts = (ts_raw || last_timestamp)
          time = ts ? Time.at(ts + FIT_EPOCH_OFFSET).utc : nil
          hr = hr_raw && hr_raw.between?(30, 240) ? hr_raw : nil
          dist_m = dist_raw ? dist_raw / 100.0 : nil

          points << TrackPoint.new(lat: lat, lon: lon, ele: ele, time: time, hr: hr, dist_m: dist_m)
        end
      end

      [pos, last_timestamp]
    end

    def decode_scalar(bytes, pos, field, arch)
      spec = BASE_TYPES[field.base_type]
      return nil unless spec
      return nil unless field.size == spec[:size]

      fmt = arch == 1 ? spec[:be] : spec[:le]
      val = bytes.byteslice(pos, field.size).unpack1(fmt)
      return nil if !spec[:invalid].nil? && val == spec[:invalid]
      return nil if val.is_a?(Float) && !val.finite?

      val
    end
  end
end
