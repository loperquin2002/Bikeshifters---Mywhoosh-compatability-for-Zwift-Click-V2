namespace BikeShifters.Core;

/// <summary>Minimal protobuf wire-format reader for Zwift's small controller messages.</summary>
public static class Protobuf
{
    public readonly record struct Field(int Number, int WireType, ulong Varint, byte[]? Bytes);

    public sealed class DecodeException(string message) : Exception(message);

    public static List<Field> Fields(ReadOnlySpan<byte> data)
    {
        var fields = new List<Field>();
        var i = 0;
        while (i < data.Length)
        {
            var key = ReadVarint(data, ref i);
            var number = (int)(key >> 3);
            var wireType = (int)(key & 7);
            switch (wireType)
            {
                case 0:
                    fields.Add(new Field(number, 0, ReadVarint(data, ref i), null));
                    break;
                case 1:
                    Need(data, i, 8);
                    fields.Add(new Field(number, 1, BitConverter.ToUInt64(data.Slice(i, 8)), null));
                    i += 8;
                    break;
                case 2:
                    var length = (int)ReadVarint(data, ref i);
                    if (length < 0) throw new DecodeException("truncated");
                    Need(data, i, length);
                    fields.Add(new Field(number, 2, 0, data.Slice(i, length).ToArray()));
                    i += length;
                    break;
                case 5:
                    Need(data, i, 4);
                    fields.Add(new Field(number, 5, BitConverter.ToUInt32(data.Slice(i, 4)), null));
                    i += 4;
                    break;
                default:
                    throw new DecodeException($"unsupported wire type {wireType}");
            }
        }
        return fields;
    }

    public static long ZigZagDecode(ulong n) => (long)(n >> 1) ^ -(long)(n & 1);

    private static void Need(ReadOnlySpan<byte> data, int index, int count)
    {
        if (index + count > data.Length) throw new DecodeException("truncated");
    }

    private static ulong ReadVarint(ReadOnlySpan<byte> data, ref int i)
    {
        ulong result = 0;
        for (var shift = 0; shift < 64; shift += 7)
        {
            if (i >= data.Length) throw new DecodeException("truncated");
            var b = data[i++];
            result |= (ulong)(b & 0x7F) << shift;
            if ((b & 0x80) == 0) return result;
        }
        throw new DecodeException("varint too long");
    }
}

public static class HexExtensions
{
    public static string ToHex(this IEnumerable<byte> bytes) => string.Join(" ", bytes.Select(b => b.ToString("X2")));
}
